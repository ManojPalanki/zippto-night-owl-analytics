USE Zippto_Night_Owl;
GO
-- Reconcile the loaded table with the executed cleaning workflow.
SELECT COUNT_BIG(*) AS total_orders,COUNT_BIG(DISTINCT order_id) AS unique_orders
FROM dbo.fact_orders;
SELECT * FROM dbo.data_quality_audit;
SELECT COUNT(*) AS hour_count FROM dbo.dim_rider_cost;
SELECT COUNT(*) AS enabled_stores FROM dbo.dim_store WHERE night_enabled=1;
SELECT COUNT(*) AS assigned_users FROM dbo.dim_experiment;
SELECT COUNT(*) AS missing_rider_cost FROM dbo.fact_orders o LEFT JOIN dbo.dim_rider_cost r ON o.[hour]=r.[hour] WHERE r.[hour] IS NULL;
SELECT COUNT(*) AS night_orders_at_disabled_stores FROM dbo.fact_orders o JOIN dbo.dim_store s ON o.store_id=s.store_id WHERE o.hour_band='Night' AND s.night_enabled=0;
SELECT SUM(gmv)-SUM(refund_amount)-SUM(net_gmv) AS gmv_reconciliation_difference FROM dbo.fact_orders;
GO
