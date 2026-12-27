USE Zippto_Night_Owl;
GO
-- Keep every assigned user in the customer-level pre/post comparison.
WITH u AS (
 SELECT e.customer_id,e.experiment_group,c.city,
 SUM(CASE WHEN o.is_post_launch=0 AND o.hour_band='Day' THEN 1 ELSE 0 END) AS pre_day_orders,
 SUM(CASE WHEN o.is_post_launch=1 AND o.hour_band='Day' THEN 1 ELSE 0 END) AS post_day_orders,
 SUM(CASE WHEN o.is_post_launch=1 AND o.hour_band='Night' THEN 1 ELSE 0 END) AS post_night_orders
 FROM dbo.dim_experiment e JOIN dbo.dim_customer c ON e.customer_id=c.customer_id
 LEFT JOIN dbo.fact_orders o ON e.customer_id=o.customer_id
 GROUP BY e.customer_id,e.experiment_group,c.city
), segment AS (
 SELECT *,CASE WHEN post_night_orders>0 THEN 'Night users' WHEN post_day_orders>0 THEN 'Day-only users' ELSE 'Inactive' END AS customer_segment
 FROM u
)
SELECT customer_segment,COUNT(*) AS customers,SUM(pre_day_orders) AS pre_day_orders,
 SUM(post_day_orders) AS post_day_orders,SUM(post_night_orders) AS night_orders,
 SUM(post_day_orders)-SUM(pre_day_orders) AS observed_day_order_change
FROM segment GROUP BY customer_segment;
GO
-- Observational pre/post differences are not a causal estimate of displacement.
