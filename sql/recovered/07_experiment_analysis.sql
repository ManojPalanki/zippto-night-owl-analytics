USE Zippto_Night_Owl;
GO

-- Compare the geographical distribution of customers
-- across the treatment and control groups.
SELECT
    e.experiment_group,
    c.city,
    COUNT(*) AS assigned_customers,
    ROUND(
        COUNT(*) * 100.0 /
        SUM(COUNT(*)) OVER (
            PARTITION BY e.experiment_group
        ), 2
    ) AS city_share_pct
FROM dbo.dim_experiment e
JOIN dbo.dim_customer c
    ON e.customer_id = c.customer_id
GROUP BY
    e.experiment_group,
    c.city
ORDER BY
    c.city,
    e.experiment_group;


    -- Aggregate historical purchasing behavior for each
-- customer before the experiment started.
WITH pre_launch AS (
    SELECT
        customer_id,
        COUNT(*) AS total_orders,
        SUM(gmv) AS total_gmv
    FROM dbo.fact_orders
    WHERE order_date < '20260928'
    GROUP BY customer_id
)

-- Retain every assigned customer, including customers
-- who placed no orders before launch.
SELECT
    e.experiment_group,
    COUNT(*) AS assigned_customers,
    COUNT(p.customer_id) AS active_customers,

    ROUND(
        COUNT(p.customer_id) * 100.0 /
        COUNT(*), 2
    ) AS active_customer_pct,

    SUM(COALESCE(p.total_orders, 0)) AS total_orders,

    ROUND(
        SUM(COALESCE(p.total_orders, 0)) * 1.0 /
        COUNT(*), 4
    ) AS orders_per_customer,

    ROUND(
        SUM(p.total_gmv) /
        NULLIF(SUM(p.total_orders), 0), 2
    ) AS avg_order_value,

    ROUND(
        SUM(COALESCE(p.total_gmv, 0)) /
        COUNT(*), 2
    ) AS gmv_per_customer

FROM dbo.dim_experiment e
LEFT JOIN pre_launch p
    ON e.customer_id = p.customer_id
GROUP BY e.experiment_group;


-- Compare night ordering behavior across experiment groups
-- while retaining customers who placed zero night orders.
WITH customer_performance AS (
    SELECT
        e.customer_id,
        e.experiment_group,
        COUNT(o.order_id) AS night_orders
    FROM dbo.dim_experiment e
    LEFT JOIN dbo.fact_orders o
        ON e.customer_id = o.customer_id
        AND o.order_date >= '20260928'
        AND o.hour_band = 'Night'
    GROUP BY
        e.customer_id,
        e.experiment_group
)

SELECT
    experiment_group,
    COUNT(*) AS assigned_customers,
    SUM(night_orders) AS total_night_orders,
    SUM(CASE WHEN night_orders > 0 THEN 1 ELSE 0 END)
        AS night_customers,
    ROUND(
        AVG(CAST(night_orders AS DECIMAL(19,8))), 6
    ) AS night_orders_per_user
FROM customer_performance
GROUP BY experiment_group;


-- Calculate night orders per assigned customer
-- for each experiment group.
WITH group_performance AS (
    SELECT
        e.experiment_group,
        COUNT(o.order_id) * 1.0 /
        NULLIF(COUNT(DISTINCT e.customer_id), 0)
            AS orders_per_user
    FROM dbo.dim_experiment e
    LEFT JOIN dbo.fact_orders o
        ON e.customer_id = o.customer_id
        AND o.order_date >= '20260928'
        AND o.hour_band = 'Night'
    GROUP BY e.experiment_group
),

-- Transform group results into comparable columns.
comparison AS (
    SELECT
        MAX(CASE WHEN experiment_group = 'control'
            THEN orders_per_user END) AS control_rate,
        MAX(CASE WHEN experiment_group = 'free_delivery'
            THEN orders_per_user END) AS treatment_rate
    FROM group_performance
)

-- Measure the absolute improvement and percentage lift.
SELECT
    ROUND(control_rate, 6) AS control_rate,
    ROUND(treatment_rate, 6) AS treatment_rate,

    ROUND(
        treatment_rate - control_rate, 6
    ) AS absolute_lift,

    ROUND(
        (treatment_rate - control_rate) * 100.0 /
        NULLIF(control_rate, 0), 2
    ) AS relative_lift_pct

FROM comparison;


-- Calculate night orders for every assigned customer,
-- including customers who placed zero night orders.
WITH customer_performance AS (
    SELECT
        e.customer_id,
        e.experiment_group,
        COUNT(o.order_id) AS night_orders
    FROM dbo.dim_experiment e
    LEFT JOIN dbo.fact_orders o
        ON e.customer_id = o.customer_id
        AND o.order_date >= '20260928'
        AND o.hour_band = 'Night'
    GROUP BY
        e.customer_id,
        e.experiment_group
),

-- Calculate sample size, mean and sample variance
-- independently for each experiment group.
group_statistics AS (
    SELECT
        experiment_group,
        COUNT(*) AS sample_size,
        AVG(CAST(night_orders AS FLOAT)) AS mean_orders,
        VAR(CAST(night_orders AS FLOAT)) AS variance
    FROM customer_performance
    GROUP BY experiment_group
),

-- Combine treatment and control group statistics.
comparison AS (
    SELECT
        c.sample_size AS control_size,
        t.sample_size AS treatment_size,
        c.mean_orders AS control_mean,
        t.mean_orders AS treatment_mean,
        c.variance AS control_variance,
        t.variance AS treatment_variance
    FROM group_statistics c
    CROSS JOIN group_statistics t
    WHERE c.experiment_group = 'control'
      AND t.experiment_group = 'free_delivery'
),

-- Calculate the observed effect and its standard error
-- without assuming equal variance between groups.
test_statistics AS (
    SELECT
        *,
        treatment_mean - control_mean AS absolute_lift,
        SQRT(
            control_variance / control_size +
            treatment_variance / treatment_size
        ) AS standard_error
    FROM comparison
)

-- Evaluate statistical significance using a large-sample
-- approximation and calculate the 95% confidence interval.
SELECT
    control_size,
    treatment_size,
    ROUND(control_mean, 6) AS control_mean,
    ROUND(treatment_mean, 6) AS treatment_mean,
    ROUND(absolute_lift, 6) AS absolute_lift,
    ROUND(standard_error, 6) AS standard_error,

    ROUND(
        absolute_lift / NULLIF(standard_error, 0), 4
    ) AS test_statistic,

    ROUND(
        absolute_lift - 1.96 * standard_error, 6
    ) AS lower_ci_95,

    ROUND(
        absolute_lift + 1.96 * standard_error, 6
    ) AS upper_ci_95,

    CASE
        WHEN standard_error IS NULL OR standard_error = 0
            THEN 'Undefined'
        WHEN ABS(absolute_lift / standard_error) > 1.96
            THEN 'Statistically Significant'
        ELSE 'Not Statistically Significant'
    END AS significance_status

FROM test_statistics;


DROP TABLE IF EXISTS #experiment_financials;

-- Calculate financial performance for each experiment group,
-- retaining all assigned customers, including inactive users.
SELECT
    e.experiment_group,
    COUNT(DISTINCT e.customer_id) AS assigned_customers,
    COUNT(o.order_id) AS total_night_orders,
    SUM(COALESCE(o.gmv, 0)) AS total_gmv,
    SUM(COALESCE(o.discount, 0)) AS total_discount,
    SUM(COALESCE(o.delivery_fee, 0)) AS total_delivery_fees,
    SUM(COALESCE(o.goods_margin, 0)) AS total_goods_margin,
    SUM(COALESCE(o.net_revenue, 0)) AS total_net_revenue,
    SUM(COALESCE(o.rider_cost, 0)) AS total_rider_cost,
    SUM(COALESCE(o.packaging_cost, 0)) AS total_packaging_cost,
    SUM(COALESCE(o.variable_contribution, 0))
        AS total_variable_contribution

INTO #experiment_financials

FROM dbo.dim_experiment e
LEFT JOIN dbo.vw_order_unit_economics o
    ON e.customer_id = o.customer_id
    AND o.order_date >= '20260928'
    AND o.order_date < '20261123'
    AND o.hour_band = 'Night'
GROUP BY e.experiment_group;


-- Compare financial performance at both order
-- and assigned-customer levels.
SELECT
    experiment_group,
    assigned_customers,
    total_night_orders,
    ROUND(total_gmv, 2) AS total_gmv,
    ROUND(total_delivery_fees, 2) AS total_delivery_fees,
    ROUND(total_variable_contribution, 2)
        AS total_variable_contribution,

    ROUND(
        total_delivery_fees /
        NULLIF(total_night_orders, 0), 2
    ) AS delivery_fee_per_order,

    ROUND(
        total_variable_contribution /
        NULLIF(total_night_orders, 0), 2
    ) AS contribution_per_order,

    ROUND(
        total_variable_contribution /
        NULLIF(assigned_customers, 0), 2
    ) AS contribution_per_user

FROM #experiment_financials;




-- Normalize financial performance by assigned customers
-- to account for the different experiment group sizes.
WITH comparison AS (
    SELECT
        c.total_night_orders * 1.0 /
            NULLIF(c.assigned_customers, 0)
            AS control_orders_per_user,

        t.total_night_orders * 1.0 /
            NULLIF(t.assigned_customers, 0)
            AS treatment_orders_per_user,

        c.total_variable_contribution /
            NULLIF(c.assigned_customers, 0)
            AS control_contribution_per_user,

        t.total_variable_contribution /
            NULLIF(t.assigned_customers, 0)
            AS treatment_contribution_per_user,

        t.assigned_customers AS treatment_customers

    FROM #experiment_financials c
    CROSS JOIN #experiment_financials t
    WHERE c.experiment_group = 'control'
      AND t.experiment_group = 'free_delivery'
)

-- Estimate incremental orders and contribution relative
-- to the control group's per-user performance.
SELECT
    ROUND(
        (treatment_orders_per_user -
         control_orders_per_user) * treatment_customers, 2
    ) AS estimated_incremental_orders,

    ROUND(
        treatment_contribution_per_user -
        control_contribution_per_user, 2
    ) AS incremental_contribution_per_user,

    ROUND(
        (treatment_contribution_per_user -
         control_contribution_per_user) * treatment_customers, 2
    ) AS estimated_incremental_contribution,

    ROUND(
        (treatment_contribution_per_user -
         control_contribution_per_user) * 100.0 /
        NULLIF(control_contribution_per_user, 0), 2
    ) AS contribution_lift_pct,

    CASE
        WHEN treatment_contribution_per_user >
             control_contribution_per_user
            THEN 'Positive Financial Impact'
        WHEN treatment_contribution_per_user <
             control_contribution_per_user
            THEN 'Negative Financial Impact'
        ELSE 'Neutral Financial Impact'
    END AS experiment_financial_status

FROM comparison;

DROP TABLE IF EXISTS #experiment_financials;



-- Calculate experiment performance by assigned customer city,
-- including customers with zero night orders.
WITH city_performance AS (
    SELECT
        c.city,
        e.experiment_group,
        COUNT(DISTINCT e.customer_id) AS assigned_customers,
        COUNT(o.order_id) AS night_orders,
        SUM(COALESCE(o.variable_contribution, 0))
            AS total_contribution
    FROM dbo.dim_experiment e
    JOIN dbo.dim_customer c
        ON e.customer_id = c.customer_id
    LEFT JOIN dbo.vw_order_unit_economics o
        ON e.customer_id = o.customer_id
        AND o.order_date >= '20260928'
        AND o.order_date < '20261123'
        AND o.hour_band = 'Night'
    GROUP BY
        c.city,
        e.experiment_group
),

-- Normalize demand and contribution by assigned users
-- to ensure a fair comparison between experiment groups.
group_metrics AS (
    SELECT
        *,
        night_orders * 1.0 /
            NULLIF(assigned_customers, 0)
            AS orders_per_user,

        total_contribution /
            NULLIF(assigned_customers, 0)
            AS contribution_per_user
    FROM city_performance
),

-- Match treatment and control performance within each city.
city_comparison AS (
    SELECT
        c.city,
        c.assigned_customers AS control_customers,
        t.assigned_customers AS treatment_customers,
        c.night_orders AS control_night_orders,
        t.night_orders AS treatment_night_orders,
        c.orders_per_user AS control_orders_per_user,
        t.orders_per_user AS treatment_orders_per_user,
        c.contribution_per_user AS control_contribution_per_user,
        t.contribution_per_user AS treatment_contribution_per_user
    FROM group_metrics c
    JOIN group_metrics t
        ON c.city = t.city
    WHERE c.experiment_group = 'control'
      AND t.experiment_group = 'free_delivery'
)

-- Measure demand lift and incremental financial impact
-- independently for each city.
SELECT
    city,
    control_customers,
    treatment_customers,
    control_night_orders,
    treatment_night_orders,

    ROUND(
        (treatment_orders_per_user -
         control_orders_per_user) * 100.0 /
        NULLIF(control_orders_per_user, 0), 2
    ) AS order_lift_pct,

    ROUND(control_contribution_per_user, 2)
        AS control_contribution_per_user,

    ROUND(treatment_contribution_per_user, 2)
        AS treatment_contribution_per_user,

    ROUND(
        (treatment_contribution_per_user -
         control_contribution_per_user) * 100.0 /
        NULLIF(control_contribution_per_user, 0), 2
    ) AS contribution_lift_pct,

    ROUND(
        (treatment_contribution_per_user -
         control_contribution_per_user) *
         treatment_customers, 2
    ) AS estimated_incremental_contribution,

    CASE
        WHEN treatment_contribution_per_user >
             control_contribution_per_user
            THEN 'Positive Financial Impact'
        WHEN treatment_contribution_per_user <
             control_contribution_per_user
            THEN 'Negative Financial Impact'
        ELSE 'Neutral Financial Impact'
    END AS financial_status

FROM city_comparison
ORDER BY order_lift_pct DESC;


DROP TABLE IF EXISTS #experiment_baseline;

-- Establish observed demand and financial performance
-- for both experiment groups.
WITH group_metrics AS (
    SELECT
        e.experiment_group,
        COUNT(DISTINCT e.customer_id) AS assigned_customers,
        COUNT(o.order_id) AS night_orders,
        SUM(COALESCE(o.variable_contribution, 0))
            AS total_contribution,
        SUM(COALESCE(o.delivery_fee, 0))
            AS total_delivery_fees
    FROM dbo.dim_experiment e
    LEFT JOIN dbo.vw_order_unit_economics o
        ON e.customer_id = o.customer_id
        AND o.order_date >= '20260928'
        AND o.order_date < '20261123'
        AND o.hour_band = 'Night'
    GROUP BY e.experiment_group
)

-- Establish the control benchmark and treatment economics
-- before applying alternative delivery charges.
SELECT
    c.night_orders * 1.0 /
        NULLIF(c.assigned_customers, 0)
        AS control_orders_per_user,

    c.total_contribution /
        NULLIF(c.assigned_customers, 0)
        AS control_contribution_per_user,

    t.night_orders * 1.0 /
        NULLIF(t.assigned_customers, 0)
        AS treatment_orders_per_user,

    (t.total_contribution - t.total_delivery_fees) /
        NULLIF(t.night_orders, 0)
        AS treatment_contribution_without_fee,

    t.assigned_customers AS treatment_customers

INTO #experiment_baseline

FROM group_metrics c
CROSS JOIN group_metrics t
WHERE c.experiment_group = 'control'
  AND t.experiment_group = 'free_delivery';


-- Estimate the minimum delivery fee at observed treatment
-- demand and the demand required if delivery remains free.
SELECT
    ROUND(control_contribution_per_user, 2)
        AS target_contribution_per_user,

    ROUND(
        control_contribution_per_user /
        NULLIF(treatment_orders_per_user, 0)
        - treatment_contribution_without_fee, 2
    ) AS break_even_delivery_fee,

    ROUND(
        control_contribution_per_user /
        NULLIF(treatment_contribution_without_fee, 0), 4
    ) AS required_orders_per_user_without_fee,

    ROUND(
        (
            control_contribution_per_user /
            NULLIF(treatment_contribution_without_fee, 0) /
            NULLIF(control_orders_per_user, 0) - 1
        ) * 100, 2
    ) AS required_order_lift_pct

FROM #experiment_baseline;



-- Validate assignment integrity, customer coverage,
-- order reconciliation and delivery-fee compliance.
WITH validation_checks AS (

    SELECT
        'Total assigned customers' AS validation_check,
        42000 AS expected_value,
        COUNT(*) AS actual_value
    FROM dbo.dim_experiment

    UNION ALL

    SELECT
        'Duplicate customer assignments',
        0,
        COUNT(*) - COUNT(DISTINCT customer_id)
    FROM dbo.dim_experiment

    UNION ALL

    SELECT
        'Invalid experiment groups',
        0,
        COUNT(*)
    FROM dbo.dim_experiment
    WHERE experiment_group IS NULL
       OR experiment_group NOT IN ('control', 'free_delivery')

    UNION ALL

    SELECT
        'Customers without experiment assignment',
        0,
        COUNT(*)
    FROM dbo.dim_customer c
    LEFT JOIN dbo.dim_experiment e
        ON c.customer_id = e.customer_id
    WHERE e.customer_id IS NULL

    UNION ALL

    SELECT
        'Assignments without valid customers',
        0,
        COUNT(*)
    FROM dbo.dim_experiment e
    LEFT JOIN dbo.dim_customer c
        ON e.customer_id = c.customer_id
    WHERE c.customer_id IS NULL

    UNION ALL

    SELECT
        'Night orders without experiment assignment',
        0,
        COUNT(*)
    FROM dbo.fact_orders o
    LEFT JOIN dbo.dim_experiment e
        ON o.customer_id = e.customer_id
    WHERE o.order_date >= '20260928'
      AND o.hour_band = 'Night'
      AND e.customer_id IS NULL

    UNION ALL

    SELECT
        'Total night orders reconciliation',
        29343,
        COUNT(*)
    FROM dbo.fact_orders
    WHERE order_date >= '20260928'
      AND hour_band = 'Night'

    UNION ALL

    SELECT
        'Free-delivery fee violations',
        0,
        COUNT(*)
    FROM dbo.fact_orders o
    JOIN dbo.dim_experiment e
        ON o.customer_id = e.customer_id
    WHERE o.order_date >= '20260928'
      AND o.hour_band = 'Night'
      AND e.experiment_group = 'free_delivery'
      AND (o.delivery_fee <> 0 OR o.delivery_fee IS NULL)

    UNION ALL

    SELECT
        'Control delivery fee violations',
        0,
        COUNT(*)
    FROM dbo.fact_orders o
    JOIN dbo.dim_experiment e
        ON o.customer_id = e.customer_id
    WHERE o.order_date >= '20260928'
      AND o.hour_band = 'Night'
      AND e.experiment_group = 'control'
      AND (o.delivery_fee <> 25 OR o.delivery_fee IS NULL)

    UNION ALL

    SELECT
        'Missing contribution calculations',
        0,
        COUNT(*)
    FROM dbo.vw_order_unit_economics
    WHERE order_date >= '20260928'
      AND hour_band = 'Night'
      AND variable_contribution IS NULL
)

-- Compare actual and expected values to identify failures.
SELECT
    validation_check,
    expected_value,
    actual_value,
    CASE
        WHEN expected_value = actual_value THEN 'PASS'
        ELSE 'FAIL'
    END AS validation_status
FROM validation_checks;


-- Compare night ordering economics with total customer
-- contribution to account for potential day-order effects.
SELECT
    e.experiment_group,
    COUNT(DISTINCT e.customer_id) AS assigned_customers,

    ROUND(
        SUM(CASE WHEN o.hour_band = 'Night'
            THEN o.variable_contribution ELSE 0 END) /
        NULLIF(COUNT(DISTINCT e.customer_id), 0), 2
    ) AS night_contribution_per_user,

    ROUND(
        SUM(CASE WHEN o.hour_band = 'Day'
            THEN o.variable_contribution ELSE 0 END) /
        NULLIF(COUNT(DISTINCT e.customer_id), 0), 2
    ) AS day_contribution_per_user,

    ROUND(
        SUM(COALESCE(o.variable_contribution, 0)) /
        NULLIF(COUNT(DISTINCT e.customer_id), 0), 2
    ) AS overall_contribution_per_user

FROM dbo.dim_experiment e
LEFT JOIN dbo.vw_order_unit_economics o
    ON e.customer_id = o.customer_id
    AND o.order_date >= '20260928'
    AND o.order_date < '20261123'
GROUP BY e.experiment_group;