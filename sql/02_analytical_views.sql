USE Zippto_Night_Owl;
GO
-- Enrich the cleaned order grain with experiment assignment and store details.
CREATE OR ALTER VIEW dbo.vw_order_analysis AS
SELECT o.*, e.experiment_group, s.night_enabled
FROM dbo.fact_orders o
JOIN dbo.dim_experiment e ON o.customer_id=e.customer_id
JOIN dbo.dim_store s ON o.store_id=s.store_id;
GO
