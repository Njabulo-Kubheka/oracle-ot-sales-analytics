/*
  OT SALES AND INVENTORY ANALYTICS
  Personal extension of the IFS244 Oracle project
  Run this in APEX: SQL Workshop, SQL Scripts, after ot_schema.sql and ot_data.sql have been run.
  Table and column names follow the standard OT sample schema. If any statement fails with
  "invalid identifier", run Section 0 and adjust the names to match your schema.
*/

/* ============================================================
   SECTION 0: CHECK THE DATA
   ============================================================ */

SELECT table_name FROM user_tables ORDER BY table_name;

SELECT 'ORDERS' AS tbl, COUNT(*) AS n FROM orders
UNION ALL SELECT 'ORDER_ITEMS', COUNT(*) FROM order_items
UNION ALL SELECT 'PRODUCTS', COUNT(*) FROM products
UNION ALL SELECT 'CUSTOMERS', COUNT(*) FROM customers
UNION ALL SELECT 'INVENTORIES', COUNT(*) FROM inventories
UNION ALL SELECT 'EMPLOYEES', COUNT(*) FROM employees;

SELECT DISTINCT status FROM orders;

SELECT table_name, column_name, data_type
FROM user_tab_columns
WHERE table_name IN ('ORDERS','ORDER_ITEMS','PRODUCTS','PRODUCT_CATEGORIES','CUSTOMERS','INVENTORIES','EMPLOYEES')
ORDER BY table_name, column_id;

/* ============================================================
   SECTION 1: ANALYTICS VIEWS
   Cancelled orders are excluded from revenue views.
   The spelling 'Canceled' must match the result of the status check above.
   ============================================================ */

CREATE OR REPLACE VIEW v_order_line_detail AS
SELECT o.order_id,
       o.order_date,
       o.status,
       o.customer_id,
       c.name AS customer_name,
       o.salesman_id,
       oi.item_id,
       oi.product_id,
       p.product_name,
       pc.category_name,
       oi.quantity,
       oi.unit_price,
       p.standard_cost,
       oi.quantity * oi.unit_price AS revenue,
       oi.quantity * p.standard_cost AS cost,
       oi.quantity * (oi.unit_price - p.standard_cost) AS profit
FROM orders o
JOIN order_items oi ON oi.order_id = o.order_id
JOIN products p ON p.product_id = oi.product_id
JOIN product_categories pc ON pc.category_id = p.category_id
JOIN customers c ON c.customer_id = o.customer_id;

CREATE OR REPLACE VIEW v_monthly_sales AS
SELECT TRUNC(order_date, 'MM') AS sales_month,
       COUNT(DISTINCT order_id) AS orders,
       SUM(revenue) AS revenue,
       SUM(profit) AS profit,
       ROUND(SUM(profit) / NULLIF(SUM(revenue), 0) * 100, 1) AS margin_pct
FROM v_order_line_detail
WHERE status <> 'Canceled'
GROUP BY TRUNC(order_date, 'MM');

CREATE OR REPLACE VIEW v_category_performance AS
SELECT category_name,
       SUM(quantity) AS units_sold,
       SUM(revenue) AS revenue,
       SUM(profit) AS profit,
       ROUND(SUM(profit) / NULLIF(SUM(revenue), 0) * 100, 1) AS margin_pct
FROM v_order_line_detail
WHERE status <> 'Canceled'
GROUP BY category_name;

CREATE OR REPLACE VIEW v_customer_revenue AS
SELECT customer_id,
       customer_name,
       COUNT(DISTINCT order_id) AS orders,
       SUM(revenue) AS revenue,
       RANK() OVER (ORDER BY SUM(revenue) DESC) AS revenue_rank
FROM v_order_line_detail
WHERE status <> 'Canceled'
GROUP BY customer_id, customer_name;

CREATE OR REPLACE VIEW v_salesperson_performance AS
SELECT e.employee_id,
       e.first_name || ' ' || e.last_name AS salesperson,
       COUNT(DISTINCT d.order_id) AS orders,
       SUM(d.revenue) AS revenue,
       SUM(d.profit) AS profit
FROM v_order_line_detail d
JOIN employees e ON e.employee_id = d.salesman_id
WHERE d.status <> 'Canceled'
GROUP BY e.employee_id, e.first_name, e.last_name;

/*
  Stock status rules (my own assumptions, document them in the README):
  No stock record: the product has no row in the inventories table at all.
  No sales: the product has stock records but no sales in the period.
  Out of stock: stock records exist, the total is zero and the product has sold.
  Stock cover = units in stock divided by units sold.
  Below 0.5 is Low stock, above 3 is Overstocked, otherwise Healthy.
*/
CREATE OR REPLACE VIEW v_stock_risk AS
SELECT p.product_id,
       p.product_name,
       pc.category_name,
       NVL(inv.stock_qty, 0) AS stock_qty,
       NVL(s.units_sold, 0) AS units_sold,
       ROUND(NVL(inv.stock_qty, 0) / NULLIF(NVL(s.units_sold, 0), 0), 2) AS stock_cover,
       CASE
         WHEN inv.stock_qty IS NULL THEN 'No stock record'
         WHEN NVL(s.units_sold, 0) = 0 THEN 'No sales'
         WHEN inv.stock_qty = 0 THEN 'Out of stock'
         WHEN inv.stock_qty / s.units_sold < 0.5 THEN 'Low stock'
         WHEN inv.stock_qty / s.units_sold > 3 THEN 'Overstocked'
         ELSE 'Healthy'
       END AS stock_status
FROM products p
JOIN product_categories pc ON pc.category_id = p.category_id
LEFT JOIN (SELECT product_id, SUM(quantity) AS stock_qty
           FROM inventories GROUP BY product_id) inv ON inv.product_id = p.product_id
LEFT JOIN (SELECT product_id, SUM(quantity) AS units_sold
           FROM v_order_line_detail WHERE status <> 'Canceled'
           GROUP BY product_id) s ON s.product_id = p.product_id;

/* ============================================================
   SECTION 2: PL/SQL
   ============================================================ */

/* Audit table and trigger: logs every change to an order status */
CREATE TABLE order_status_log (
  log_id     NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  order_id   NUMBER NOT NULL,
  old_status VARCHAR2(20),
  new_status VARCHAR2(20),
  changed_at TIMESTAMP DEFAULT SYSTIMESTAMP,
  changed_by VARCHAR2(128)
);

CREATE OR REPLACE TRIGGER trg_orders_status_audit
AFTER UPDATE OF status ON orders
FOR EACH ROW
WHEN (OLD.status <> NEW.status)
BEGIN
  INSERT INTO order_status_log (order_id, old_status, new_status, changed_by)
  VALUES (:OLD.order_id, :OLD.status, :NEW.status, SYS_CONTEXT('USERENV', 'SESSION_USER'));
END;
/

/*
  Procedure: adds an item to an order after checking stock, then deducts the stock
  from the warehouses that hold the most units. It does not commit, so the caller
  (an APEX page process, or you in SQL Commands) decides when to commit or roll back.
*/
CREATE OR REPLACE PROCEDURE sp_add_order_item (
  p_order_id   IN orders.order_id%TYPE,
  p_product_id IN products.product_id%TYPE,
  p_quantity   IN NUMBER
) AS
  v_price      products.list_price%TYPE;
  v_available  NUMBER;
  v_remaining  NUMBER := p_quantity;
  v_take       NUMBER;
  v_item_id    NUMBER;
BEGIN
  IF p_quantity IS NULL OR p_quantity <= 0 THEN
    RAISE_APPLICATION_ERROR(-20001, 'Quantity must be greater than zero.');
  END IF;

  BEGIN
    SELECT list_price INTO v_price FROM products WHERE product_id = p_product_id;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RAISE_APPLICATION_ERROR(-20003, 'Product not found.');
  END;

  SELECT NVL(SUM(quantity), 0) INTO v_available
  FROM inventories WHERE product_id = p_product_id;

  IF v_available < p_quantity THEN
    RAISE_APPLICATION_ERROR(-20002, 'Insufficient stock. Available: ' || v_available);
  END IF;

  SELECT NVL(MAX(item_id), 0) + 1 INTO v_item_id
  FROM order_items WHERE order_id = p_order_id;

  INSERT INTO order_items (order_id, item_id, product_id, quantity, unit_price)
  VALUES (p_order_id, v_item_id, p_product_id, p_quantity, v_price);

  FOR r IN (SELECT warehouse_id, quantity
            FROM inventories
            WHERE product_id = p_product_id AND quantity > 0
            ORDER BY quantity DESC) LOOP
    EXIT WHEN v_remaining <= 0;
    v_take := LEAST(r.quantity, v_remaining);
    UPDATE inventories
    SET quantity = quantity - v_take
    WHERE product_id = p_product_id AND warehouse_id = r.warehouse_id;
    v_remaining := v_remaining - v_take;
  END LOOP;
END sp_add_order_item;
/

/* ============================================================
   SECTION 3: TEST THE PROCEDURE AND TRIGGER
   Run these one at a time in SQL Commands, not in the script runner.
   ============================================================ */

/* Pick an order and a product with stock */
SELECT order_id FROM orders FETCH FIRST 1 ROWS ONLY;
SELECT product_id, SUM(quantity) AS stock FROM inventories
GROUP BY product_id ORDER BY stock DESC FETCH FIRST 3 ROWS ONLY;

/* Test 1: success, then roll back so your data stays unchanged. Replace 1 and 2 with your own ids. */
BEGIN
  sp_add_order_item(p_order_id => 1, p_product_id => 2, p_quantity => 3);
  DBMS_OUTPUT.PUT_LINE('Item added');
  ROLLBACK;
END;
/

/* Test 2: should fail with ORA-20002 because the quantity is far above stock */
BEGIN
  sp_add_order_item(p_order_id => 1, p_product_id => 2, p_quantity => 999999);
END;
/

/* Test 3: trigger. Change a status, check the log, then roll back. */
UPDATE orders SET status = 'Shipped' WHERE order_id = 1;
SELECT * FROM order_status_log;
ROLLBACK;

/* ============================================================
   SECTION 4: QUERIES FOR YOUR INSIGHTS PANEL AND README
   ============================================================ */

SELECT status, COUNT(*) AS orders,
       ROUND(COUNT(*) / SUM(COUNT(*)) OVER () * 100, 1) AS pct
FROM orders GROUP BY status;

SELECT category_name, revenue, margin_pct,
       ROUND(revenue / SUM(revenue) OVER () * 100, 1) AS pct_of_total
FROM v_category_performance ORDER BY revenue DESC;

SELECT customer_name, revenue,
       ROUND(revenue / SUM(revenue) OVER () * 100, 1) AS pct_of_total
FROM v_customer_revenue ORDER BY revenue DESC FETCH FIRST 10 ROWS ONLY;

SELECT ROUND(SUM(CASE WHEN revenue_rank <= 10 THEN revenue END) / SUM(revenue) * 100, 1) AS top10_customer_share_pct
FROM v_customer_revenue;

SELECT stock_status, COUNT(*) AS products FROM v_stock_risk GROUP BY stock_status;

SELECT * FROM v_monthly_sales ORDER BY sales_month;

SELECT salesperson, orders, revenue, profit FROM v_salesperson_performance ORDER BY revenue DESC;

/* ============================================================
   SECTION 5: EXPORTS FOR POWER BI
   Run each query in SQL Commands and use the Download option in the results toolbar to save a CSV.
   ============================================================ */

SELECT * FROM v_order_line_detail WHERE status <> 'Canceled';
SELECT * FROM v_stock_risk;
