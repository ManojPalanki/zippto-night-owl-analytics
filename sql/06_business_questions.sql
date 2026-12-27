USE Zippto_Night_Owl;
GO
-- Q1 | Count all cleaned delivered orders across the complete dataset.
SELECT COUNT_BIG(*) AS total_delivered_orders FROM dbo.fact_orders;
GO
-- Q2 | Rank city net GMV after linked refunds since launch.
SELECT DENSE_RANK() OVER(ORDER BY SUM(net_gmv) DESC) AS city_rank,city,
 SUM(gmv) AS gross_gmv,SUM(refund_amount) AS refunds,SUM(net_gmv) AS net_gmv
FROM dbo.fact_orders WHERE is_post_launch=1 GROUP BY city ORDER BY city_rank;
GO
-- Q3 | Calculate the share of delivered orders placed during night hours.
SELECT COUNT_BIG(*) AS total_orders,
 SUM(CASE WHEN hour_band='Night' THEN 1 ELSE 0 END) AS night_orders,
 100.0*SUM(CASE WHEN hour_band='Night' THEN 1 ELSE 0 END)/NULLIF(COUNT_BIG(*),0) AS night_share_pct
FROM dbo.fact_orders WHERE is_post_launch=1;
GO
-- Q4 | Compare gross basket value before refunds by time band.
SELECT hour_band,AVG(gmv) AS average_order_value
FROM dbo.fact_orders WHERE is_post_launch=1 GROUP BY hour_band;
GO
-- Q5 | Compare on-time deliveries using the promised duration.
SELECT hour_band,100.0*SUM(CASE WHEN delivered_minutes<=promised_minutes THEN 1 ELSE 0 END)/NULLIF(COUNT_BIG(*),0) AS on_time_pct
FROM dbo.fact_orders WHERE is_post_launch=1 GROUP BY hour_band;
GO
-- Q6 | Include complete fixed night costs while calculating contribution per order.
SELECT hour_band,SUM(total_orders) AS total_orders,SUM(total_fixed_cost) AS total_fixed_cost,
 SUM(total_contribution) AS contribution,
 SUM(total_contribution)/NULLIF(SUM(total_orders),0) AS contribution_per_order
FROM dbo.vw_city_band_profitability GROUP BY hour_band;
GO
-- Q7 | Rank the cities by night contribution per order, lowest first.
SELECT city,total_orders,total_contribution,total_contribution/NULLIF(total_orders,0) AS contribution_per_order,
 DENSE_RANK() OVER(ORDER BY total_contribution/NULLIF(total_orders,0)) AS loss_rank
FROM dbo.vw_city_band_profitability WHERE hour_band='Night' AND total_orders>0 ORDER BY loss_rank;
GO
-- Q8 | Count repeat night customers among customers who placed a night order.
WITH c AS (
 SELECT customer_id,COUNT_BIG(*) AS orders FROM dbo.fact_orders
 WHERE hour_band='Night' AND is_post_launch=1 GROUP BY customer_id
)
SELECT COUNT_BIG(*) AS night_customers,SUM(CASE WHEN orders>=2 THEN 1 ELSE 0 END) AS repeat_customers,
 100.0*SUM(CASE WHEN orders>=2 THEN 1 ELSE 0 END)/NULLIF(COUNT_BIG(*),0) AS night_repeat_pct FROM c;
GO
-- Q9 | Compare refunded GMV as a percentage of gross GMV.
SELECT hour_band,100.0*SUM(refund_amount)/NULLIF(SUM(gmv),0) AS refund_rate_pct
FROM dbo.fact_orders WHERE is_post_launch=1 GROUP BY hour_band;
GO
-- Q10 | Reconcile exact and normalized duplicate removals from the raw audit.
SELECT SUM(rows_affected) AS duplicates_removed FROM dbo.data_quality_audit
WHERE issue IN ('Exact duplicates','Disguised duplicates');
GO
-- Q11 | Count raw timestamp records stamped in UTC, before deduplication.
SELECT rows_affected AS raw_utc_rows FROM dbo.data_quality_audit WHERE issue='Mixed UTC and IST timestamps';
GO
-- Q12 | Include all assigned users, even those without an order.
WITH e AS (
 SELECT a.experiment_group,COUNT(DISTINCT a.customer_id) AS assigned_users,COUNT(o.order_id) AS night_orders,
 1.0*COUNT(o.order_id)/NULLIF(COUNT(DISTINCT a.customer_id),0) AS orders_per_user
 FROM dbo.dim_experiment a LEFT JOIN dbo.fact_orders o
 ON a.customer_id=o.customer_id AND o.hour_band='Night' AND o.is_post_launch=1
 GROUP BY a.experiment_group
)
SELECT e.*,100.0*(e.orders_per_user-c.orders_per_user)/NULLIF(c.orders_per_user,0) AS lift_pct
FROM e CROSS JOIN (SELECT orders_per_user FROM e WHERE experiment_group='control') c;
GO
