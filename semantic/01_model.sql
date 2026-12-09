-- Semantic Views: the star schema plus the live CRM, as one governed model.
--
-- dbt builds the tables; the semantic layer says what they mean. `make semantic`
-- runs three files in order:
--
--   01_model.sql    hand-written: which table is which entity, its key, and
--                   how the entities join (the agent never guesses a join)
--   02_metrics.sql  GENERATED from stack.yaml by engine/render.py: dimensions,
--                   facts and metrics, the same definitions the marts use
--   03_publish.sql  hand-written: a verified question, then publish
--
-- The result is one view, SEM_SALES.ORDERS. An agent asks
--
--   SELECT acquisition_channel, revenue FROM SEM_SALES.ORDERS GROUP BY acquisition_channel
--
-- and the layer writes the joins, across Exasol and PostgreSQL, itself.
-- Entity names are the dbt model names; aliases match the marts (f, d_*).
--
-- Requires: `make all`, `make federate`, and the semantic-views add-on
-- (`exakit marketplace semantic-views`).

-- 1. The model. Its published views land in schema SEM_SALES.
EXECUTE SCRIPT SEMANTIC_ADMIN.CREATE_MODEL(
  'sales', 'SEM_SALES',
  'E-commerce orders (Exasol star schema) joined live to the CRM customer master (PostgreSQL, via VS_CRM).',
  NULL);

-- 2. Entities: model, name, schema, table, alias, key, description, grain.
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_ENTITY('sales', 'fct_orders',   'SALES',  'FCT_ORDERS',   'f',            'f.order_id',
  'One row per order, from SALES.FCT_ORDERS (local Exasol table built by dbt).', 'Order');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_ENTITY('sales', 'dim_category', 'SALES',  'DIM_CATEGORY', 'd_category',   'd_category.category_key',
  'Product category dimension, from SALES.DIM_CATEGORY.', 'Category');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_ENTITY('sales', 'dim_region',   'SALES',  'DIM_REGION',   'd_region',     'd_region.region_key',
  'Sales region dimension, from SALES.DIM_REGION.', 'Region');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_ENTITY('sales', 'dim_customer', 'SALES',  'DIM_CUSTOMER', 'd_customer',   'd_customer.customer_key',
  'Customer dimension with lifetime-value segment, from SALES.DIM_CUSTOMER.', 'Customer');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_ENTITY('sales', 'crm_customer', 'VS_CRM', 'CUSTOMERS',    'crm_customer', 'crm_customer.customer_id',
  'CRM customer master. External source: PostgreSQL through the postgresql connector (virtual schema VS_CRM), read live, never copied.', 'CRM customer');

-- 3. Keys: each entity is unique on its key. This is what lets the layer prove
--    a join is many-to-one, so a metric can never be inflated by fan-out.
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_UNIQUE_KEY_WITH_COLUMNS('sales', 'fct_orders',   'order_pk',    'PRIMARY', 'One row per order',    'NATIVE', '[{"ordinal_position":1,"column_name":"order_id"}]');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_UNIQUE_KEY_WITH_COLUMNS('sales', 'dim_category', 'category_pk', 'PRIMARY', 'One row per category', 'NATIVE', '[{"ordinal_position":1,"column_name":"category_key"}]');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_UNIQUE_KEY_WITH_COLUMNS('sales', 'dim_region',   'region_pk',   'PRIMARY', 'One row per region',   'NATIVE', '[{"ordinal_position":1,"column_name":"region_key"}]');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_UNIQUE_KEY_WITH_COLUMNS('sales', 'dim_customer', 'customer_pk', 'PRIMARY', 'One row per customer', 'NATIVE', '[{"ordinal_position":1,"column_name":"customer_key"}]');
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_UNIQUE_KEY_WITH_COLUMNS('sales', 'crm_customer', 'crm_pk',      'PRIMARY', 'One row per customer', 'NATIVE', '[{"ordinal_position":1,"column_name":"customer_id"}]');

-- 4. The semantic view, rooted at the order.
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_SEMANTIC_OBJECT('sales', 'ORDERS', 'fct_orders',
  'Orders with revenue metrics, sliceable by category, region, customer, payment, month and CRM attributes.');

-- 5. Relationships: name, from, to, join, cardinality, join type.
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP('sales', 'order_to_category', 'fct_orders', 'dim_category', 'f.category_key = d_category.category_key',  'MANY_TO_ONE', 'LEFT', NULL);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP_KEY_MAPPING('sales', 'order_to_category', 'category_key', NULL, 'category_key', NULL, 1);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP('sales', 'order_to_region',   'fct_orders', 'dim_region',   'f.region_key = d_region.region_key',        'MANY_TO_ONE', 'LEFT', NULL);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP_KEY_MAPPING('sales', 'order_to_region', 'region_key', NULL, 'region_key', NULL, 1);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP('sales', 'order_to_customer', 'fct_orders', 'dim_customer', 'f.customer_key = d_customer.customer_key',  'MANY_TO_ONE', 'LEFT', NULL);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP_KEY_MAPPING('sales', 'order_to_customer', 'customer_key', NULL, 'customer_key', NULL, 1);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP('sales', 'order_to_crm',      'fct_orders', 'crm_customer', 'f.customer_key = crm_customer.customer_id', 'MANY_TO_ONE', 'LEFT', NULL);
EXECUTE SCRIPT SEMANTIC_ADMIN.ADD_RELATIONSHIP_KEY_MAPPING('sales', 'order_to_crm', 'customer_key', NULL, 'customer_id', NULL, 1);

-- 6. Dimensions, facts and metrics: semantic/02_metrics.sql, generated.
