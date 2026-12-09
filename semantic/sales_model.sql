-- Semantic Views: the star schema plus the live CRM, as one governed model.
--
-- dbt builds the tables; this file says what they mean. It registers
--   entities       which table is which business thing, and its key
--   relationships  how they join (the agent never guesses a join)
--   dimensions     what you may group and filter by
--   facts/metrics  what you may add up, defined once
-- and publishes the result as one view, SEM_SALES.ORDERS. An agent then asks
--
--   SELECT acquisition_channel, revenue, avg_order_value
--   FROM SEM_SALES.ORDERS GROUP BY acquisition_channel
--
-- and the layer writes the joins, across Exasol and PostgreSQL, itself.
--
-- Requires: `make all`, `make federate`, and the semantic-views add-on
-- (`exakit marketplace semantic-views`). Run with `make semantic`.

-- 1. The model. Its published views land in schema SEM_SALES.
EXECUTE SCRIPT SEMANTIC_ADMIN.CREATE_MODEL(
  'sales', 'SEM_SALES',
  'E-commerce orders (Exasol star schema) joined live to the CRM customer master (PostgreSQL, via VS_CRM).',
  NULL);

-- 2. Entities: model, name, schema, table, alias, key, description, grain.
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_ENTITY('sales', 'sales_order', 'SALES',  'FCT_ORDERS',   'o',   'o.order_id',
  'One row per order, from SALES.FCT_ORDERS (local Exasol table built by dbt).', 'Order');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_ENTITY('sales', 'category',    'SALES',  'DIM_CATEGORY', 'cat', 'cat.category_key',
  'Product category dimension, from SALES.DIM_CATEGORY.', 'Category');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_ENTITY('sales', 'region',      'SALES',  'DIM_REGION',   'reg', 'reg.region_key',
  'Sales region dimension, from SALES.DIM_REGION.', 'Region');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_ENTITY('sales', 'crm_customer', 'VS_CRM', 'CUSTOMERS',   'crm', 'crm.customer_id',
  'CRM customer master. External source: PostgreSQL through the postgresql connector (virtual schema VS_CRM), read live, never copied.', 'Customer');

-- 3. Keys: each entity is unique on its key. This is what lets the layer prove
--    a join is many-to-one, so a metric can never be inflated by fan-out.
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_UNIQUE_KEY_WITH_COLUMNS('sales', 'sales_order',  'order_pk',    'PRIMARY', 'One row per order',    'NATIVE', '[{"ordinal_position":1,"column_name":"order_id"}]');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_UNIQUE_KEY_WITH_COLUMNS('sales', 'category',     'category_pk', 'PRIMARY', 'One row per category', 'NATIVE', '[{"ordinal_position":1,"column_name":"category_key"}]');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_UNIQUE_KEY_WITH_COLUMNS('sales', 'region',       'region_pk',   'PRIMARY', 'One row per region',   'NATIVE', '[{"ordinal_position":1,"column_name":"region_key"}]');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_UNIQUE_KEY_WITH_COLUMNS('sales', 'crm_customer', 'customer_pk', 'PRIMARY', 'One row per customer', 'NATIVE', '[{"ordinal_position":1,"column_name":"customer_id"}]');

-- 4. The semantic view, rooted at the order.
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_SEMANTIC_OBJECT('sales', 'ORDERS', 'sales_order',
  'Orders with revenue metrics, sliceable by category, region, payment, month and CRM attributes.');

-- 5. Relationships: name, from, to, join, cardinality, join type.
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP('sales', 'order_to_category', 'sales_order', 'category',     'o.category_key = cat.category_key', 'MANY_TO_ONE', 'LEFT', NULL);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP_KEY_MAPPING('sales', 'order_to_category', 'category_key', NULL, 'category_key', NULL, 1);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP('sales', 'order_to_region',   'sales_order', 'region',       'o.region_key = reg.region_key',     'MANY_TO_ONE', 'LEFT', NULL);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP_KEY_MAPPING('sales', 'order_to_region', 'region_key', NULL, 'region_key', NULL, 1);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP('sales', 'order_to_customer', 'sales_order', 'crm_customer', 'o.customer_key = crm.customer_id',  'MANY_TO_ONE', 'LEFT', NULL);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP_KEY_MAPPING('sales', 'order_to_customer', 'customer_key', NULL, 'customer_id', NULL, 1);

-- 6. Dimensions, facts and metrics in one Semantic DDL statement: one
--    validation, one rollback. Facts are row-level and PRIVATE; metrics are the
--    public aggregates and mirror stack.yaml, so a mart and the semantic view
--    give the same number. (Wrapped in APPLY_..._OR_FAIL so any SQL client can
--    run it and a refusal fails `make`; quotes inside are doubled.)
EXECUTE SCRIPT SEMANTIC_ADMIN.APPLY_SEMANTIC_DEFINITION_OR_FAIL('
  ALTER SEMANTIC VIEW sales.ORDERS
  REPLACE DIMENSIONS (
    DIMENSION product_category    ON ENTITY category     AS cat.category_name        RETURNS VARCHAR(50) COMMENT ''Beauty, Clothing, Electronics, Home'' CERTIFIED,
    DIMENSION region              ON ENTITY region       AS reg.region_name          RETURNS VARCHAR(50) COMMENT ''East, North, South, West'' CERTIFIED,
    DIMENSION payment_method      ON ENTITY sales_order  AS o.payment_method         RETURNS VARCHAR(50) COMMENT ''Card, COD, Wallet'' CERTIFIED,
    DIMENSION order_month         ON ENTITY sales_order  AS o.order_month            RETURNS DATE        COMMENT ''First day of the order month'' CERTIFIED,
    DIMENSION order_year          ON ENTITY sales_order  AS o.order_year             RETURNS DECIMAL(4,0) COMMENT ''Calendar year of the order'' CERTIFIED,
    DIMENSION is_future_order     ON ENTITY sales_order  AS o.is_future_order        RETURNS BOOLEAN     COMMENT ''TRUE when the order date lies after today (the dataset is synthetic and runs to 2035)'' CERTIFIED,
    DIMENSION acquisition_channel ON ENTITY crm_customer AS crm.acquisition_channel  RETURNS VARCHAR(20) COMMENT ''From the CRM (PostgreSQL, live): Organic, Paid Search, Social, Referral, Email'' CERTIFIED,
    DIMENSION loyalty_member      ON ENTITY crm_customer AS crm.loyalty_member       RETURNS BOOLEAN     COMMENT ''From the CRM (PostgreSQL, live): member of the loyalty programme'' CERTIFIED
  )
  REPLACE FACTS (
    FACT net_revenue     ON ENTITY sales_order AS o.net_revenue     RETURNS DECIMAL(18,2) ADDITIVE COMMENT ''Revenue after discount'' PRIVATE,
    FACT gross_amount    ON ENTITY sales_order AS o.gross_revenue   RETURNS DECIMAL(21,2) ADDITIVE COMMENT ''Revenue before discount'' PRIVATE,
    FACT discount_value  ON ENTITY sales_order AS o.discount_amount RETURNS DECIMAL(22,2) ADDITIVE COMMENT ''Discount given on the order'' PRIVATE,
    FACT quantity        ON ENTITY sales_order AS o.quantity        RETURNS DECIMAL(9,0)  ADDITIVE COMMENT ''Units on the order'' PRIVATE,
    FACT order_one       ON ENTITY sales_order AS 1                 RETURNS DECIMAL(1,0)  ADDITIVE COMMENT ''One per order, for counting orders'' PRIVATE,
    FACT customer_rating ON ENTITY sales_order AS o.customer_rating RETURNS DECIMAL(3,1)  ADDITIVE COMMENT ''Rating 1.0 to 5.0'' PRIVATE,
    FACT delivery_days   ON ENTITY sales_order AS o.delivery_days   RETURNS DECIMAL(5,0)  ADDITIVE COMMENT ''Days from order to delivery'' PRIVATE
  )
  REPLACE METRICS (
    METRIC revenue           AS SUM(net_revenue)     ON ENTITY sales_order RETURNS DECIMAL(36,2) FORMAT ''currency'' COMMENT ''Net revenue after discount'' SYNONYMS (''net revenue'', ''sales'') ADDITIVE PUBLIC CERTIFIED,
    METRIC gross_revenue     AS SUM(gross_amount)    ON ENTITY sales_order RETURNS DECIMAL(36,2) FORMAT ''currency'' COMMENT ''Revenue before discount'' ADDITIVE PUBLIC CERTIFIED,
    METRIC discount_amount   AS SUM(discount_value)  ON ENTITY sales_order RETURNS DECIMAL(36,2) FORMAT ''currency'' COMMENT ''Total discount given away'' ADDITIVE PUBLIC CERTIFIED,
    METRIC orders            AS SUM(order_one)       ON ENTITY sales_order RETURNS DECIMAL(18,0) FORMAT ''count''    COMMENT ''Number of orders'' ADDITIVE PUBLIC CERTIFIED,
    METRIC units             AS SUM(quantity)        ON ENTITY sales_order RETURNS DECIMAL(18,0) FORMAT ''count''    COMMENT ''Units sold'' ADDITIVE PUBLIC CERTIFIED,
    METRIC avg_order_value   AS revenue / NULLIF(orders, 0)                       ON ENTITY sales_order RETURNS DOUBLE FORMAT ''currency'' COMMENT ''Net revenue per order'' SYNONYMS (''aov'') RATIO PUBLIC CERTIFIED,
    METRIC avg_rating        AS SUM(customer_rating) / NULLIF(SUM(order_one), 0)  ON ENTITY sales_order RETURNS DOUBLE COMMENT ''Average customer rating, 1 to 5'' RATIO PUBLIC CERTIFIED,
    METRIC avg_delivery_days AS SUM(delivery_days) / NULLIF(SUM(order_one), 0)    ON ENTITY sales_order RETURNS DOUBLE COMMENT ''Average days from order to delivery'' RATIO PUBLIC CERTIFIED
  )', FALSE);

-- 7. What the agent should know before it answers.
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_AGENT_INSTRUCTION('sales', 'MODEL', 'sales', 'GENERAL',
  'The dataset is synthetic and has order dates up to 2035. Unless the user asks about future orders, filter is_future_order = FALSE and say that you did.',
  NULL, 10);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_VERIFIED_QUERY('sales', 'ORDERS',
  'Revenue by acquisition channel',
  'Which acquisition channel brings in the most revenue, and the highest order value?',
  '{"model":"sales","object":"ORDERS","metrics":["revenue","orders","avg_order_value"],"dimensions":["acquisition_channel"],"filters":[{"field":"is_future_order","op":"=","value":false}],"order_by":[{"field":"revenue","direction":"desc"}]}',
  '{"columns":["acquisition_channel","revenue","orders","avg_order_value"],"grain":"one row per acquisition_channel"}',
  TRUE);

-- 8. Validate and publish SEM_SALES.ORDERS.
EXECUTE SCRIPT SEMANTIC_ADMIN.PUBLISH_MODEL('sales');
