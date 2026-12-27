USE Zippto_Night_Owl;
GO
-- Calculate variable contribution once for each delivered order.
CREATE OR ALTER VIEW dbo.vw_order_unit_economics AS
SELECT o.*, CAST((o.gmv-o.discount)*c.gross_margin_on_goods AS decimal(19,6)) AS goods_margin,
 CAST((o.gmv-o.discount)*c.gross_margin_on_goods+o.delivery_fee AS decimal(19,6)) AS net_revenue,
 r.rider_cost_per_order AS rider_cost, c.packaging_cost_per_order AS packaging_cost,
 r.rider_cost_per_order+c.packaging_cost_per_order AS total_variable_cost,
 CAST((o.gmv-o.discount)*c.gross_margin_on_goods+o.delivery_fee-r.rider_cost_per_order-c.packaging_cost_per_order AS decimal(19,6)) AS variable_contribution
FROM dbo.fact_orders o
JOIN dbo.dim_rider_cost r ON o.[hour]=r.[hour]
CROSS JOIN dbo.cost_assumptions c WHERE c.config_id=1;
GO
-- Build the complete operating schedule before joining orders, preserving empty store-nights.
CREATE OR ALTER VIEW dbo.vw_store_night_economics AS
WITH n AS (
 SELECT store_id,order_date,COUNT(*) AS night_orders,SUM(net_revenue) AS net_revenue,
 SUM(total_variable_cost) AS variable_cost,SUM(variable_contribution) AS variable_contribution
 FROM dbo.vw_order_unit_economics WHERE hour_band='Night' AND is_post_launch=1
 GROUP BY store_id,order_date
)
SELECT s.store_id,s.city,d.order_date AS operating_date,d.week_number,
 COALESCE(n.night_orders,0) AS night_orders,COALESCE(n.net_revenue,0) AS net_revenue,
 COALESCE(n.variable_cost,0) AS total_variable_cost,COALESCE(n.variable_contribution,0) AS variable_contribution,
 c.night_store_cost_per_store_per_night_inr AS fixed_store_cost,
 c.night_store_cost_per_store_per_night_inr/NULLIF(n.night_orders,0) AS fixed_cost_per_order,
 CASE WHEN COALESCE(n.night_orders,0)=0 THEN c.night_store_cost_per_store_per_night_inr ELSE 0 END AS unallocated_fixed_cost,
 COALESCE(n.variable_contribution,0)-c.night_store_cost_per_store_per_night_inr AS final_contribution
FROM dbo.dim_store s CROSS JOIN dbo.dim_date d CROSS JOIN dbo.cost_assumptions c
LEFT JOIN n ON s.store_id=n.store_id AND d.order_date=n.order_date
WHERE s.night_enabled=1 AND c.config_id=1 AND d.order_date>='20260928' AND d.order_date<'20261123';
GO
-- Aggregate orders and fixed costs separately before combining financial totals.
CREATE OR ALTER VIEW dbo.vw_city_band_profitability AS
WITH o AS (
 SELECT city,hour_band,COUNT_BIG(*) AS total_orders,SUM(net_revenue) AS total_net_revenue,
 SUM(rider_cost) AS total_rider_cost,SUM(packaging_cost) AS total_packaging_cost,
 SUM(total_variable_cost) AS total_variable_cost,SUM(variable_contribution) AS variable_contribution
 FROM dbo.vw_order_unit_economics WHERE is_post_launch=1 GROUP BY city,hour_band
), f AS (
 SELECT city,'Night' AS hour_band,SUM(fixed_store_cost) AS total_fixed_cost
 FROM dbo.vw_store_night_economics GROUP BY city
)
SELECT COALESCE(o.city,f.city) AS city,COALESCE(o.hour_band,f.hour_band) AS hour_band,
 COALESCE(o.total_orders,0) AS total_orders,COALESCE(o.total_net_revenue,0) AS total_net_revenue,
 COALESCE(o.total_rider_cost,0) AS total_rider_cost,COALESCE(o.total_packaging_cost,0) AS total_packaging_cost,
 COALESCE(o.total_variable_cost,0) AS total_variable_cost,COALESCE(f.total_fixed_cost,0) AS total_fixed_cost,
 COALESCE(o.variable_contribution,0)-COALESCE(f.total_fixed_cost,0) AS total_contribution
FROM o FULL OUTER JOIN f ON o.city=f.city AND o.hour_band=f.hour_band;
GO
-- Verify all fixed costs and all night orders are represented.
SELECT COUNT(*) AS store_nights,SUM(fixed_store_cost) AS fixed_cost,
 SUM(night_orders) AS night_orders,SUM(final_contribution) AS final_contribution
FROM dbo.vw_store_night_economics;
SELECT city,store_id,COUNT(*) AS operating_nights,SUM(night_orders) AS orders,
 SUM(final_contribution) AS contribution,
 SUM(final_contribution)/NULLIF(SUM(night_orders),0) AS contribution_per_order,
 CASE WHEN SUM(variable_contribution)>0 AND SUM(night_orders)>0
 THEN CEILING((SUM(fixed_store_cost)/COUNT(*))/(SUM(variable_contribution)/NULLIF(SUM(night_orders),0))) END AS break_even_orders
FROM dbo.vw_store_night_economics GROUP BY city,store_id ORDER BY contribution;
GO
