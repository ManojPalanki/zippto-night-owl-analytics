USE Zippto_Night_Owl;
GO
-- Inspect group assignment and exposure without conditioning on purchase.
SELECT experiment_group,COUNT(*) AS assigned_users FROM dbo.dim_experiment GROUP BY experiment_group;
SELECT c.city,e.experiment_group,COUNT(*) AS assigned_users
FROM dbo.dim_experiment e JOIN dbo.dim_customer c ON e.customer_id=c.customer_id GROUP BY c.city,e.experiment_group;
-- Compare actual free-delivery compliance for night purchases.
SELECT e.experiment_group,COUNT(*) AS night_orders,
 SUM(CASE WHEN o.delivery_fee=0 THEN 1 ELSE 0 END) AS zero_fee_orders,AVG(o.delivery_fee) AS avg_fee
FROM dbo.vw_order_unit_economics o JOIN dbo.dim_experiment e ON o.customer_id=e.customer_id
WHERE o.is_post_launch=1 AND o.hour_band='Night' GROUP BY e.experiment_group;
-- Produce one row per assigned customer for statistical testing in Python.
SELECT e.customer_id,e.experiment_group,c.city,COUNT(o.order_id) AS night_orders,
 COALESCE(SUM(o.gmv),0) AS night_gmv,COALESCE(SUM(o.variable_contribution),0) AS night_variable_contribution
FROM dbo.dim_experiment e JOIN dbo.dim_customer c ON e.customer_id=c.customer_id
LEFT JOIN dbo.vw_order_unit_economics o ON e.customer_id=o.customer_id AND o.is_post_launch=1 AND o.hour_band='Night'
GROUP BY e.customer_id,e.experiment_group,c.city;
GO
