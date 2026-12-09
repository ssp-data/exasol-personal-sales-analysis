-- 7. What the agent should know before it answers: an instruction, and a
--    reviewed example question it can reuse.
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
