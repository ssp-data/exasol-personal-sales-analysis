-- Semantic SQL: name dimensions and metrics, the layer writes the joins.
-- acquisition_channel comes live from PostgreSQL, revenue from Exasol.
SELECT acquisition_channel, revenue, orders, avg_order_value
FROM SEM_SALES.ORDERS
WHERE is_future_order = FALSE
GROUP BY acquisition_channel
ORDER BY revenue DESC;

-- One definition, one number: the same figures as SALES.MART_REVENUE_BY_CATEGORY.
-- (Joining a semantic view to another table is refused, SEMANTIC_QUERY_012:
-- the layer will not let a join silently double-count its metrics.)
SELECT product_category, revenue, discount_amount, orders, avg_order_value
FROM SEM_SALES.ORDERS
GROUP BY product_category
ORDER BY revenue DESC;
