# OT Sales and Inventory Analytics

An Oracle SQL, PL/SQL and APEX analytics project on a computer hardware seller database, extended with my own analytics views, business logic and a Power BI dashboard.

Live app: [[add your public APEX link here]](https://oracleapex.com/ords/r/ot_portfolio/ot-sales-and-inventory-analytics/dashboard?session=106251317038635)

## Overview

This project started as a group assignment for the Business Information Systems module (IFS244) at the University of the Western Cape. The original brief covered an APEX web application with reports, dashboards, an order entry form and create, read, update and delete operations.

After the assignment, I rebuilt and extended it as a personal project. I added an analytics layer in SQL, business logic in PL/SQL, a stock risk view, and a Power BI dashboard on the same data. The group work is credited at the bottom of this page.

The data is a standard sample database. It is not real company data.

## What I added

| Area | What I built |
|---|---|
| SQL views | Order line detail with revenue, cost and profit, monthly sales, category performance, customer revenue ranking, salesperson performance and stock risk |
| PL/SQL procedure | sp_add_order_item checks the quantity, confirms stock is available, adds the order item at the current list price and deducts stock from the warehouses with the most units |
| PL/SQL trigger | trg_orders_status_audit writes every order status change to an audit table |
| APEX application | Dashboard with KPI badges and charts, a stock risk report, order management and an order item entry page that calls the procedure |
| Power BI | The same data rebuilt as an interactive dashboard with DAX measures and slicers |

## Data model

The database has 12 tables: regions, countries, locations, warehouses, employees, product categories, products, customers, contacts, orders, order items and inventories. [Add your ER diagram image here]

## Stock risk rules

These thresholds are my own assumptions. Stock cover is units in stock divided by units sold.

| Stock cover | Status |
|---|---|
| Below 0.5 | Low stock |
| Above 3 | Overstocked |
| Between 0.5 and 3 | Healthy |
| No sales | No sales |

## Key findings

Fill these in from the queries in Section 4 of ot_portfolio_analytics.sql. Only use numbers you have checked.

1. Cancelled orders make up 15.2 percent of all orders.
2. CPU generates 36.8 percent of revenue, with a margin of 18 percent.
3. The top 10 customers account for 55.1 percent of revenue.
4. 73 products are flagged Low stock and 75 are Overstocked.
5. Monthly revenue Rose between March and october.

## Recommendations

1. Replenish the products flagged Low stock, starting with the highest revenue items.
2. Review pricing or promotions on Overstocked products.
3. Build account plans for the top customers to protect the revenue they bring.
4. Investigate the reasons behind cancelled orders.

## How to run it

1. Create a free workspace at apex.oracle.com.
2. In SQL Workshop, run your OT schema and data scripts in SQL Scripts.
3. Run sql/ot_portfolio_analytics.sql, Sections 0 to 2.
4. Import apex/application.sql through App Builder, then Import.
5. Open the Power BI file in the powerbi folder and refresh from the CSV exports.

## Tools

Oracle SQL, PL/SQL, Oracle APEX, Power BI, DAX, GitHub

## Credits

The original assignment was completed as a group at the University of the Western Cape. The analytics views, PL/SQL, extended APEX pages and Power BI dashboard in this repository are my own additions.

## Author

Njabulo Kubheka, BCom Information Systems, University of the Western Cape
