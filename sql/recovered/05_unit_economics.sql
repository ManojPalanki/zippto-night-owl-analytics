USE Zippto_Night_Owl;
GO
SET NOCOUNT ON;
GO

-- ============================================================
-- COST VALIDATION
-- ============================================================

-- Check the configured goods margin, packaging and nightly costs.
SELECT * FROM dbo.cost_assumptions WHERE config_id = 1;

-- Verify rider costs for every hour of the day.
SELECT * FROM dbo.dim_rider_cost ORDER BY [hour];

-- Count night-enabled stores in each city.
SELECT city, COUNT(*) AS night_enabled_stores
FROM dbo.dim_store
WHERE night_enabled = 1
GROUP BY city
ORDER BY city;

-- Establish the post-launch order volume and GMV baseline.
SELECT hour_band, COUNT(*) AS total_orders,
       SUM(gmv) AS total_gmv, SUM(refund_amount) AS total_refunds,
       SUM(net_gmv) AS total_net_gmv
FROM dbo.fact_orders
WHERE order_date >= '20260928' AND order_date < '20261123'
GROUP BY hour_band;

-- Identify orders without an hourly rider cost.
SELECT COUNT(*) AS missing_cost_mappings
FROM dbo.fact_orders o
LEFT JOIN dbo.dim_rider_cost r ON o.[hour] = r.[hour]
WHERE r.[hour] IS NULL;
GO

-- ============================================================
-- ORDER-LEVEL UNIT ECONOMICS
-- ============================================================

-- Preserve one row per delivered order. Use the supplied cost
-- configuration rather than hard-coding financial assumptions.
CREATE OR ALTER VIEW dbo.vw_order_unit_economics AS
SELECT o.*,
       x.goods_margin,
       x.goods_margin + o.delivery_fee AS net_revenue,
       r.rider_cost_per_order AS rider_cost,
       c.packaging_cost_per_order AS packaging_cost,
       r.rider_cost_per_order + c.packaging_cost_per_order
           AS total_variable_cost,
       x.goods_margin + o.delivery_fee - r.rider_cost_per_order
           - c.packaging_cost_per_order AS variable_contribution
FROM dbo.fact_orders o
LEFT JOIN dbo.dim_rider_cost r ON o.[hour] = r.[hour]
CROSS JOIN dbo.cost_assumptions c
CROSS APPLY (
    SELECT CAST((o.gmv - o.discount) * c.gross_margin_on_goods
                AS DECIMAL(19,6)) AS goods_margin
) x
WHERE c.config_id = 1;
GO

-- Inspect financial calculations and verify the order grain.
SELECT TOP (20) * FROM dbo.vw_order_unit_economics ORDER BY order_id;

SELECT (SELECT COUNT(*) FROM dbo.fact_orders) AS fact_order_count,
       (SELECT COUNT(*) FROM dbo.vw_order_unit_economics)
           AS view_order_count;

-- Compare contribution before allocating fixed store costs.
SELECT hour_band, COUNT(*) AS total_orders,
       ROUND(SUM(net_revenue), 2) AS total_net_revenue,
       ROUND(SUM(rider_cost), 2) AS total_rider_cost,
       ROUND(SUM(packaging_cost), 2) AS total_packaging_cost,
       ROUND(SUM(total_variable_cost), 2) AS total_variable_cost,
       ROUND(SUM(variable_contribution), 2) AS variable_contribution,
       ROUND(AVG(variable_contribution), 2) AS variable_contribution_per_order
FROM dbo.vw_order_unit_economics
WHERE order_date >= '20260928' AND order_date < '20261123'
GROUP BY hour_band;
GO

-- ============================================================
-- STORE-NIGHT OPERATING ECONOMICS
-- ============================================================

-- Start from the complete store-night schedule. A LEFT JOIN
-- retains the cost of operating nights with no delivered orders.
CREATE OR ALTER VIEW dbo.vw_store_night_economics AS
WITH night_orders AS (
    SELECT store_id, order_date, COUNT(*) AS night_orders,
           SUM(gmv) AS total_gmv,
           SUM(net_gmv) AS total_net_gmv,
           SUM(net_revenue) AS total_net_revenue,
           SUM(total_variable_cost) AS total_variable_cost,
           SUM(variable_contribution) AS variable_contribution
    FROM dbo.vw_order_unit_economics
    WHERE hour_band = 'Night'
      AND order_date >= '20260928' AND order_date < '20261123'
    GROUP BY store_id, order_date
)
SELECT f.store_id, s.city, f.order_date AS operating_date,
       COALESCE(n.night_orders, 0) AS night_orders,
       COALESCE(n.total_gmv, 0) AS total_gmv,
       COALESCE(n.total_net_gmv, 0) AS total_net_gmv,
       COALESCE(n.total_net_revenue, 0) AS total_net_revenue,
       COALESCE(n.total_variable_cost, 0) AS total_variable_cost,
       COALESCE(n.variable_contribution, 0) AS variable_contribution,
       f.fixed_night_cost AS fixed_store_cost,
       CAST(f.fixed_night_cost / NULLIF(n.night_orders, 0)
            AS DECIMAL(19,6)) AS fixed_cost_per_order,
       CASE WHEN COALESCE(n.night_orders, 0) = 0
            THEN f.fixed_night_cost ELSE 0 END AS unallocated_fixed_cost,
       COALESCE(n.variable_contribution, 0) - f.fixed_night_cost
           AS final_contribution,
       CASE WHEN COALESCE(n.variable_contribution, 0) > f.fixed_night_cost
                THEN 'Profitable'
            WHEN COALESCE(n.variable_contribution, 0) = f.fixed_night_cost
                THEN 'Break-even'
            ELSE 'Loss-making' END AS profitability_status
FROM dbo.fact_store_night f
JOIN dbo.dim_store s ON f.store_id = s.store_id
LEFT JOIN night_orders n
    ON f.store_id = n.store_id AND f.order_date = n.order_date
WHERE f.order_date >= '20260928' AND f.order_date < '20261123';
GO

-- Inspect store-night records and quantify idle operating costs.
SELECT TOP (20) * FROM dbo.vw_store_night_economics
ORDER BY operating_date, store_id;

SELECT COUNT(*) AS total_store_nights,
       COUNT(DISTINCT store_id) AS total_stores,
       COUNT(DISTINCT operating_date) AS operating_dates,
       SUM(fixed_store_cost) AS total_fixed_cost,
       SUM(CASE WHEN night_orders = 0 THEN 1 ELSE 0 END) AS zero_order_nights,
       SUM(unallocated_fixed_cost) AS idle_operating_cost
FROM dbo.vw_store_night_economics;

-- ============================================================
-- CITY AND HOUR-BAND PROFITABILITY
-- ============================================================
GO

-- Aggregate orders and fixed expenses independently to avoid
-- multiplying a store-night expense by its number of orders.
CREATE OR ALTER VIEW dbo.vw_city_band_profitability AS
WITH orders AS (
    SELECT s.city, o.hour_band, COUNT(*) AS total_orders,
           SUM(o.gmv) AS total_gmv,
           SUM(o.net_gmv) AS total_net_gmv,
           SUM(o.refund_amount) AS total_refunds,
           SUM(o.net_revenue) AS total_net_revenue,
           SUM(o.rider_cost) AS total_rider_cost,
           SUM(o.packaging_cost) AS total_packaging_cost,
           SUM(o.total_variable_cost) AS total_variable_cost,
           SUM(o.variable_contribution) AS variable_contribution
    FROM dbo.vw_order_unit_economics o
    JOIN dbo.dim_store s ON o.store_id = s.store_id
    WHERE o.order_date >= '20260928' AND o.order_date < '20261123'
    GROUP BY s.city, o.hour_band
),
fixed_costs AS (
    SELECT city, 'Night' AS hour_band,
           SUM(fixed_store_cost) AS total_fixed_cost,
           SUM(unallocated_fixed_cost) AS idle_operating_cost
    FROM dbo.vw_store_night_economics
    GROUP BY city
)
SELECT COALESCE(o.city, f.city) AS city,
       COALESCE(o.hour_band, f.hour_band) AS hour_band,
       COALESCE(o.total_orders, 0) AS total_orders,
       COALESCE(o.total_gmv, 0) AS total_gmv,
       COALESCE(o.total_net_gmv, 0) AS total_net_gmv,
       COALESCE(o.total_refunds, 0) AS total_refunds,
       COALESCE(o.total_net_revenue, 0) AS total_net_revenue,
       COALESCE(o.total_rider_cost, 0) AS total_rider_cost,
       COALESCE(o.total_packaging_cost, 0) AS total_packaging_cost,
       COALESCE(o.total_variable_cost, 0) AS total_variable_cost,
       COALESCE(o.variable_contribution, 0) AS variable_contribution,
       COALESCE(f.total_fixed_cost, 0) AS total_fixed_cost,
       COALESCE(f.idle_operating_cost, 0) AS idle_operating_cost,
       COALESCE(o.variable_contribution, 0)
           - COALESCE(f.total_fixed_cost, 0) AS total_contribution
FROM orders o
FULL OUTER JOIN fixed_costs f
    ON o.city = f.city AND o.hour_band = f.hour_band;
GO

-- Compare complete profitability of night and day orders.
SELECT hour_band, SUM(total_orders) AS total_orders,
       ROUND(SUM(total_gmv), 2) AS total_gmv,
       ROUND(SUM(total_net_gmv), 2) AS total_net_gmv,
       ROUND(SUM(total_net_revenue), 2) AS total_net_revenue,
       ROUND(SUM(total_rider_cost), 2) AS total_rider_cost,
       ROUND(SUM(total_packaging_cost), 2) AS total_packaging_cost,
       ROUND(SUM(total_variable_cost), 2) AS total_variable_cost,
       ROUND(SUM(total_fixed_cost), 2) AS total_fixed_cost,
       ROUND(SUM(total_variable_cost + total_fixed_cost), 2)
           AS total_operating_cost,
       ROUND(SUM(total_contribution), 2) AS total_contribution,
       ROUND(SUM(total_net_revenue) / NULLIF(SUM(total_orders), 0), 2)
           AS revenue_per_order,
       ROUND(SUM(total_variable_cost + total_fixed_cost)
             / NULLIF(SUM(total_orders), 0), 2) AS cost_per_order,
       ROUND(SUM(total_contribution) / NULLIF(SUM(total_orders), 0), 2)
           AS contribution_per_order,
       ROUND(SUM(total_contribution) / NULLIF(SUM(total_net_revenue), 0)
             * 100, 2) AS contribution_margin_pct,
       CASE WHEN SUM(total_contribution) > 0 THEN 'Profitable'
            WHEN SUM(total_contribution) = 0 THEN 'Break-even'
            ELSE 'Loss-making' END AS profitability_status
FROM dbo.vw_city_band_profitability
GROUP BY hour_band;

-- Show the full financial breakdown for both hour bands in every city.
SELECT city, hour_band, total_orders,
       ROUND(total_gmv, 2) AS total_gmv,
       ROUND(total_net_revenue, 2) AS total_net_revenue,
       ROUND(total_rider_cost, 2) AS total_rider_cost,
       ROUND(total_packaging_cost, 2) AS total_packaging_cost,
       ROUND(total_variable_cost, 2) AS total_variable_cost,
       ROUND(total_fixed_cost, 2) AS total_fixed_cost,
       ROUND(idle_operating_cost, 2) AS idle_operating_cost,
       ROUND(total_contribution, 2) AS total_contribution,
       ROUND(total_contribution / NULLIF(total_orders, 0), 2)
           AS contribution_per_order,
       CASE WHEN total_contribution > 0 THEN 'Profitable'
            WHEN total_contribution = 0 THEN 'Break-even'
            ELSE 'Loss-making' END AS profitability_status
FROM dbo.vw_city_band_profitability
ORDER BY city, hour_band;

-- Rank night cities using unrounded contribution per order.
-- A city without orders has no defined per-order margin.
SELECT DENSE_RANK() OVER (
           ORDER BY total_contribution / NULLIF(total_orders, 0)
       ) AS loss_rank,
       city, total_orders,
       ROUND(total_net_revenue, 2) AS total_net_revenue,
       ROUND(total_variable_cost, 2) AS total_variable_cost,
       ROUND(total_fixed_cost, 2) AS total_fixed_cost,
       ROUND(total_contribution, 2) AS total_contribution,
       ROUND(total_contribution / NULLIF(total_orders, 0), 2)
           AS contribution_per_order
FROM dbo.vw_city_band_profitability
WHERE hour_band = 'Night' AND total_orders > 0
ORDER BY loss_rank, city;

-- ============================================================
-- STORE-LEVEL PROFITABILITY
-- ============================================================

-- Compare store demand, contribution and the consistency of profits.
SELECT store_id, city, COUNT(*) AS operating_nights,
       SUM(night_orders) AS total_orders,
       ROUND(AVG(CAST(night_orders AS DECIMAL(19,4))), 2)
           AS avg_orders_per_night,
       SUM(CASE WHEN night_orders = 0 THEN 1 ELSE 0 END)
           AS zero_order_nights,
       ROUND(SUM(total_net_revenue), 2) AS total_net_revenue,
       ROUND(SUM(total_variable_cost), 2) AS total_variable_cost,
       ROUND(SUM(fixed_store_cost), 2) AS total_fixed_cost,
       ROUND(SUM(unallocated_fixed_cost), 2) AS idle_operating_cost,
       ROUND(SUM(final_contribution), 2) AS total_contribution,
       ROUND(SUM(final_contribution) / NULLIF(SUM(night_orders), 0), 2)
           AS contribution_per_order,
       ROUND(AVG(final_contribution), 2) AS contribution_per_night,
       SUM(CASE WHEN final_contribution > 0 THEN 1 ELSE 0 END)
           AS profitable_nights,
       SUM(CASE WHEN final_contribution < 0 THEN 1 ELSE 0 END)
           AS loss_making_nights,
       ROUND(SUM(CASE WHEN final_contribution > 0 THEN 1 ELSE 0 END)
             * 100.0 / NULLIF(COUNT(*), 0), 2) AS profitable_nights_pct,
       CASE WHEN SUM(final_contribution) > 0 THEN 'Profitable'
            WHEN SUM(final_contribution) = 0 THEN 'Break-even'
            ELSE 'Loss-making' END AS profitability_status
FROM dbo.vw_store_night_economics
GROUP BY store_id, city
ORDER BY total_contribution;

-- ============================================================
-- HOURLY DEMAND AND VARIABLE CONTRIBUTION
-- ============================================================

-- Compare all hours before fixed expenses, because the cost sheet
-- defines fixed operating costs per night, not per hour.
SELECT [hour], hour_band, COUNT(*) AS total_orders,
       ROUND(SUM(gmv), 2) AS total_gmv,
       ROUND(AVG(gmv), 2) AS avg_order_value,
       ROUND(SUM(net_revenue), 2) AS total_net_revenue,
       ROUND(AVG(rider_cost), 2) AS avg_rider_cost,
       ROUND(SUM(packaging_cost), 2) AS total_packaging_cost,
       ROUND(SUM(total_variable_cost), 2) AS total_variable_cost,
       ROUND(SUM(variable_contribution), 2) AS variable_contribution,
       ROUND(AVG(variable_contribution), 2) AS variable_contribution_per_order,
       DENSE_RANK() OVER (ORDER BY AVG(variable_contribution) DESC)
           AS contribution_rank
FROM dbo.vw_order_unit_economics
WHERE order_date >= '20260928' AND order_date < '20261123'
GROUP BY [hour], hour_band
ORDER BY [hour];

-- Measure demand concentration across the four night hours.
SELECT [hour], COUNT(*) AS total_orders,
       ROUND(COUNT(*) * 100.0
             / NULLIF(SUM(COUNT(*)) OVER (), 0), 2) AS night_order_share_pct,
       ROUND(AVG(gmv), 2) AS avg_order_value,
       ROUND(AVG(net_revenue), 2) AS revenue_per_order,
       ROUND(AVG(total_variable_cost), 2) AS variable_cost_per_order,
       ROUND(SUM(variable_contribution), 2) AS variable_contribution,
       ROUND(AVG(variable_contribution), 2) AS variable_contribution_per_order
FROM dbo.vw_order_unit_economics
WHERE hour_band = 'Night'
  AND order_date >= '20260928' AND order_date < '20261123'
GROUP BY [hour]
ORDER BY [hour];

-- ============================================================
-- STORE-LEVEL BREAK-EVEN ANALYSIS
-- ============================================================

-- Estimate the nightly order volume needed to recover fixed costs.
-- The estimate assumes historical variable contribution stays constant.
WITH store_metrics AS (
    SELECT store_id, city, COUNT(*) AS operating_nights,
           SUM(night_orders) AS total_orders,
           SUM(variable_contribution) AS total_variable_contribution,
           SUM(fixed_store_cost) AS total_fixed_cost,
           SUM(final_contribution) AS total_contribution
    FROM dbo.vw_store_night_economics
    GROUP BY store_id, city
),
unit_metrics AS (
    SELECT *,
           CAST(total_orders AS DECIMAL(19,4))
               / NULLIF(operating_nights, 0) AS avg_orders_per_night,
           total_variable_contribution / NULLIF(total_orders, 0)
               AS variable_contribution_per_order,
           total_fixed_cost / NULLIF(operating_nights, 0)
               AS fixed_cost_per_night
    FROM store_metrics
),
break_even AS (
    SELECT *,
           CASE WHEN variable_contribution_per_order > 0
                THEN CEILING(fixed_cost_per_night
                             / variable_contribution_per_order)
           END AS break_even_orders_per_night
    FROM unit_metrics
)
SELECT store_id, city, operating_nights, total_orders,
       ROUND(avg_orders_per_night, 2) AS avg_orders_per_night,
       ROUND(variable_contribution_per_order, 2)
           AS variable_contribution_per_order,
       ROUND(fixed_cost_per_night, 2) AS fixed_cost_per_night,
       break_even_orders_per_night,
       CASE WHEN break_even_orders_per_night IS NULL THEN NULL
            WHEN avg_orders_per_night >= break_even_orders_per_night THEN 0
            ELSE CEILING(break_even_orders_per_night - avg_orders_per_night)
       END AS additional_orders_required,
       CASE WHEN break_even_orders_per_night IS NULL THEN NULL
            WHEN avg_orders_per_night >= break_even_orders_per_night THEN 0
            ELSE ROUND((break_even_orders_per_night - avg_orders_per_night)
                       * 100.0 / NULLIF(avg_orders_per_night, 0), 2)
       END AS required_order_growth_pct,
       ROUND(total_contribution, 2) AS total_contribution,
       CASE WHEN total_orders = 0 THEN 'No demand'
            WHEN variable_contribution_per_order <= 0
                THEN 'Non-positive unit economics'
            WHEN total_contribution >= 0 THEN 'Break-even achieved'
            ELSE 'Below break-even' END AS break_even_status
FROM break_even
ORDER BY total_contribution;

-- ============================================================
-- FINAL RECONCILIATION AND DATA VALIDATION
-- ============================================================

-- Compare independent order and store-night totals. Financial
-- checks allow one paisa of rounding difference.
WITH order_checks AS (
    SELECT COUNT(*) AS total_orders,
           COUNT(DISTINCT order_id) AS unique_orders,
           COUNT(CASE WHEN net_revenue IS NULL
                        OR total_variable_cost IS NULL
                        OR variable_contribution IS NULL THEN 1 END)
               AS invalid_orders
    FROM dbo.vw_order_unit_economics
),
night_totals AS (
    SELECT COUNT(*) AS night_orders,
           SUM(gmv) AS total_gmv,
           SUM(refund_amount) AS total_refunds,
           SUM(net_gmv) AS total_net_gmv,
           SUM(net_revenue) AS total_net_revenue,
           SUM(total_variable_cost) AS total_variable_cost,
           SUM(variable_contribution) AS variable_contribution
    FROM dbo.vw_order_unit_economics
    WHERE hour_band = 'Night'
      AND order_date >= '20260928' AND order_date < '20261123'
),
store_totals AS (
    SELECT COUNT(*) AS store_nights,
           COUNT(DISTINCT store_id) AS total_stores,
           COUNT(DISTINCT operating_date) AS operating_dates,
           SUM(night_orders) AS night_orders,
           SUM(total_net_revenue) AS total_net_revenue,
           SUM(total_variable_cost) AS total_variable_cost,
           SUM(variable_contribution) AS variable_contribution,
           SUM(fixed_store_cost) AS total_fixed_cost,
           SUM(final_contribution) AS final_contribution,
           SUM(CASE WHEN night_orders = 0 THEN fixed_store_cost ELSE 0 END)
               AS expected_idle_cost,
           SUM(unallocated_fixed_cost) AS actual_idle_cost
    FROM dbo.vw_store_night_economics
),
checks AS (
    SELECT 'Order count reconciliation' AS validation_check,
           (SELECT COUNT(*) FROM dbo.fact_orders) AS expected_value,
           total_orders AS actual_value FROM order_checks
    UNION ALL SELECT 'Unique orders in analytical view',
           total_orders, unique_orders FROM order_checks
    UNION ALL SELECT 'Missing financial calculations',
           0, invalid_orders FROM order_checks
    UNION ALL SELECT 'Night-enabled stores', 16, total_stores FROM store_totals
    UNION ALL SELECT 'Operating dates', 56, operating_dates FROM store_totals
    UNION ALL SELECT 'Store-night combinations', 896, store_nights FROM store_totals
    UNION ALL SELECT 'Total fixed operating cost', 2060800.00,
           total_fixed_cost FROM store_totals
    UNION ALL SELECT 'Night order reconciliation', n.night_orders, s.night_orders
           FROM night_totals n CROSS JOIN store_totals s
    UNION ALL SELECT 'Net GMV reconciliation', total_gmv - total_refunds,
           total_net_gmv FROM night_totals
    UNION ALL SELECT 'Revenue reconciliation', n.total_net_revenue,
           s.total_net_revenue FROM night_totals n CROSS JOIN store_totals s
    UNION ALL SELECT 'Variable cost reconciliation', n.total_variable_cost,
           s.total_variable_cost FROM night_totals n CROSS JOIN store_totals s
    UNION ALL SELECT 'Variable contribution reconciliation',
           total_net_revenue - total_variable_cost,
           variable_contribution FROM night_totals
    UNION ALL SELECT 'Final contribution reconciliation',
           n.variable_contribution - s.total_fixed_cost,
           s.final_contribution FROM night_totals n CROSS JOIN store_totals s
    UNION ALL SELECT 'Idle operating cost reconciliation',
           expected_idle_cost, actual_idle_cost FROM store_totals
)
SELECT validation_check,
       ROUND(expected_value, 2) AS expected_value,
       ROUND(actual_value, 2) AS actual_value,
       ROUND(actual_value - expected_value, 2) AS difference,
       CASE WHEN expected_value IS NOT NULL AND actual_value IS NOT NULL
                  AND ABS(actual_value - expected_value) <= 0.01
            THEN 'PASS' ELSE 'FAIL' END AS validation_status
FROM checks;

-- Detect missing store-night combinations in the operating schedule.
-- The expected result is zero rows.
SELECT s.store_id, d.order_date
FROM dbo.dim_store s
CROSS JOIN dbo.dim_date d
LEFT JOIN dbo.vw_store_night_economics n
    ON s.store_id = n.store_id AND d.order_date = n.operating_date
WHERE s.night_enabled = 1
  AND d.order_date >= '20260928' AND d.order_date < '20261123'
  AND n.store_id IS NULL;

-- Detect duplicate store-night records. Expected: zero rows.
SELECT store_id, operating_date, COUNT(*) AS duplicate_count
FROM dbo.vw_store_night_economics
GROUP BY store_id, operating_date
HAVING COUNT(*) > 1;

-- Detect night orders that have no matching store-night cost.
-- The expected result is zero.
SELECT COUNT(*) AS unmatched_night_orders
FROM dbo.vw_order_unit_economics o
LEFT JOIN dbo.vw_store_night_economics n
    ON o.store_id = n.store_id AND o.order_date = n.operating_date
WHERE o.hour_band = 'Night'
  AND o.order_date >= '20260928' AND o.order_date < '20261123'
  AND n.store_id IS NULL;

