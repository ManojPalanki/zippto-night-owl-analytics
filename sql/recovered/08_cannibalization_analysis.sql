USE Zippto_Night_Owl;
GO

-- Measure daytime purchasing behavior before and after
-- the launch of night delivery for every assigned customer.
WITH customer_behavior AS (
    SELECT
        e.customer_id,
        e.experiment_group,

        SUM(CASE 
            WHEN o.order_date < '20260928'
            THEN 1 ELSE 0 
        END) AS pre_launch_day_orders,

        SUM(CASE 
            WHEN o.order_date >= '20260928'
            THEN 1 ELSE 0 
        END) AS post_launch_day_orders,

        SUM(CASE 
            WHEN o.order_date < '20260928'
            THEN o.gmv ELSE 0 
        END) AS pre_launch_day_gmv,

        SUM(CASE 
            WHEN o.order_date >= '20260928'
            THEN o.gmv ELSE 0 
        END) AS post_launch_day_gmv

    FROM dbo.dim_experiment e
    LEFT JOIN dbo.fact_orders o
        ON e.customer_id = o.customer_id
        AND o.hour_band = 'Day'
        AND o.order_date >= '20260803'
        AND o.order_date < '20261123'

    GROUP BY
        e.customer_id,
        e.experiment_group
),

-- Aggregate purchasing behavior by experiment group
-- while retaining customers with zero daytime orders.
group_behavior AS (
    SELECT
        experiment_group,
        COUNT(*) AS assigned_customers,

        SUM(pre_launch_day_orders) AS pre_day_orders,
        SUM(post_launch_day_orders) AS post_day_orders,

        AVG(CAST(pre_launch_day_orders AS DECIMAL(19,6)))
            AS pre_orders_per_user,

        AVG(CAST(post_launch_day_orders AS DECIMAL(19,6)))
            AS post_orders_per_user,

        AVG(CAST(pre_launch_day_gmv AS DECIMAL(19,6)))
            AS pre_gmv_per_user,

        AVG(CAST(post_launch_day_gmv AS DECIMAL(19,6)))
            AS post_gmv_per_user

    FROM customer_behavior
    GROUP BY experiment_group
)

-- Compare daytime demand and spending across
-- equally sized observation periods.
SELECT
    experiment_group,
    assigned_customers,
    pre_day_orders,
    post_day_orders,

    ROUND(pre_orders_per_user, 4)
        AS pre_orders_per_user,

    ROUND(post_orders_per_user, 4)
        AS post_orders_per_user,

    ROUND(
        post_orders_per_user - pre_orders_per_user, 4
    ) AS absolute_order_change,

    ROUND(
        (post_orders_per_user - pre_orders_per_user)
        * 100.0 / NULLIF(pre_orders_per_user, 0), 2
    ) AS day_order_change_pct,

    ROUND(pre_gmv_per_user, 2)
        AS pre_gmv_per_user,

    ROUND(post_gmv_per_user, 2)
        AS post_gmv_per_user,

    ROUND(
        (post_gmv_per_user - pre_gmv_per_user)
        * 100.0 / NULLIF(pre_gmv_per_user, 0), 2
    ) AS day_gmv_change_pct

FROM group_behavior;





-- Calculate daytime orders before and after launch
-- for every assigned customer, including inactive customers.
WITH customer_behavior AS (
    SELECT
        e.customer_id,
        e.experiment_group,

        SUM(CASE
            WHEN o.order_date < '20260928'
            THEN 1 ELSE 0
        END) AS pre_day_orders,

        SUM(CASE
            WHEN o.order_date >= '20260928'
            THEN 1 ELSE 0
        END) AS post_day_orders

    FROM dbo.dim_experiment e
    LEFT JOIN dbo.fact_orders o
        ON e.customer_id = o.customer_id
        AND o.hour_band = 'Day'
        AND o.order_date >= '20260803'
        AND o.order_date < '20261123'

    GROUP BY
        e.customer_id,
        e.experiment_group
),

-- Normalize daytime order volumes by assigned customers
-- to ensure a fair comparison between experiment groups.
group_metrics AS (
    SELECT
        experiment_group,

        AVG(CAST(pre_day_orders AS DECIMAL(19,8)))
            AS pre_orders_per_user,

        AVG(CAST(post_day_orders AS DECIMAL(19,8)))
            AS post_orders_per_user

    FROM customer_behavior
    GROUP BY experiment_group
),

-- Combine treatment and control group purchasing behavior.
comparison AS (
    SELECT
        c.pre_orders_per_user AS control_pre,
        c.post_orders_per_user AS control_post,
        t.pre_orders_per_user AS treatment_pre,
        t.post_orders_per_user AS treatment_post

    FROM group_metrics c
    CROSS JOIN group_metrics t

    WHERE c.experiment_group = 'control'
      AND t.experiment_group = 'free_delivery'
),

-- Estimate the change in daytime orders attributable
-- to the treatment relative to the control group.
effect AS (
    SELECT
        *,
        control_post - control_pre AS control_change,
        treatment_post - treatment_pre AS treatment_change,

        (treatment_post - treatment_pre) -
        (control_post - control_pre) AS did_effect

    FROM comparison
)

-- Present the estimated treatment effect and its direction.
SELECT
    ROUND(control_pre, 4) AS control_pre,
    ROUND(control_post, 4) AS control_post,
    ROUND(treatment_pre, 4) AS treatment_pre,
    ROUND(treatment_post, 4) AS treatment_post,

    ROUND(control_change, 4) AS control_change,
    ROUND(treatment_change, 4) AS treatment_change,

    ROUND(did_effect, 6) AS did_effect,

    ROUND(
        did_effect * 100.0 /
        NULLIF(treatment_pre, 0), 2
    ) AS did_effect_pct,

    CASE
        WHEN did_effect < 0
            THEN 'Potential Cannibalization'
        WHEN did_effect > 0
            THEN 'Potential Complementary Demand'
        ELSE 'No Observed Effect'
    END AS demand_impact

FROM effect;


-- Measure daytime and nighttime purchasing behavior
-- for all customers assigned to the experiment.
WITH customer_behavior AS (
    SELECT
        e.customer_id,
        e.experiment_group,

        SUM(CASE
            WHEN o.hour_band = 'Day'
             AND o.order_date < '20260928'
            THEN 1 ELSE 0
        END) AS pre_day_orders,

        SUM(CASE
            WHEN o.hour_band = 'Day'
             AND o.order_date >= '20260928'
            THEN 1 ELSE 0
        END) AS post_day_orders,

        SUM(CASE
            WHEN o.hour_band = 'Night'
             AND o.order_date >= '20260928'
            THEN 1 ELSE 0
        END) AS post_night_orders

    FROM dbo.dim_experiment e
    LEFT JOIN dbo.fact_orders o
        ON e.customer_id = o.customer_id
        AND o.order_date >= '20260803'
        AND o.order_date < '20261123'

    GROUP BY
        e.customer_id,
        e.experiment_group
),

-- Normalize order volumes by assigned customers
-- including customers who placed no orders.
group_metrics AS (
    SELECT
        experiment_group,
        COUNT(*) AS assigned_customers,

        CAST(AVG(CAST(pre_day_orders AS DECIMAL(19,8)))
            AS DECIMAL(19,8)) AS pre_day_per_user,

        CAST(AVG(CAST(post_day_orders AS DECIMAL(19,8)))
            AS DECIMAL(19,8)) AS post_day_per_user,

        CAST(AVG(CAST(post_night_orders AS DECIMAL(19,8)))
            AS DECIMAL(19,8)) AS night_per_user

    FROM customer_behavior
    GROUP BY experiment_group
),

-- Estimate incremental night demand and daytime demand
-- changes relative to the control group.
experiment_effect AS (
    SELECT
        t.assigned_customers AS treatment_customers,

        t.night_per_user - c.night_per_user
            AS night_lift_per_user,

        (t.post_day_per_user - t.pre_day_per_user) -
        (c.post_day_per_user - c.pre_day_per_user)
            AS day_did_effect

    FROM group_metrics c
    CROSS JOIN group_metrics t

    WHERE c.experiment_group = 'control'
      AND t.experiment_group = 'free_delivery'
),

-- Convert per-user effects into estimated order volumes
-- across the treatment customer population.
order_impact AS (
    SELECT
        treatment_customers,

        night_lift_per_user * treatment_customers
            AS incremental_night_orders,

        day_did_effect * treatment_customers
            AS incremental_day_orders,

        CASE
            WHEN day_did_effect < 0
            THEN ABS(day_did_effect) * treatment_customers
            ELSE 0
        END AS displaced_day_orders

    FROM experiment_effect
)

-- Quantify genuine incremental demand and the share
-- of additional night orders potentially replacing day orders.
SELECT
    treatment_customers,

    ROUND(incremental_night_orders, 2)
        AS incremental_night_orders,

    ROUND(incremental_day_orders, 2)
        AS incremental_day_orders,

    ROUND(displaced_day_orders, 2)
        AS displaced_day_orders,

    ROUND(
        incremental_night_orders + incremental_day_orders, 2
    ) AS net_incremental_orders,

    CASE
        WHEN incremental_night_orders > 0
        THEN ROUND(
            displaced_day_orders * 100.0 /
            incremental_night_orders, 2
        )
        ELSE NULL
    END AS cannibalization_rate_pct

FROM order_impact;



-- Measure daytime and nighttime purchasing behavior
-- for all customers assigned to the experiment.
WITH customer_behavior AS (
    SELECT
        e.customer_id,
        e.experiment_group,

        SUM(CASE
            WHEN o.hour_band = 'Day'
             AND o.order_date < '20260928'
            THEN 1 ELSE 0
        END) AS pre_day_orders,

        SUM(CASE
            WHEN o.hour_band = 'Day'
             AND o.order_date >= '20260928'
            THEN 1 ELSE 0
        END) AS post_day_orders,

        SUM(CASE
            WHEN o.hour_band = 'Night'
             AND o.order_date >= '20260928'
            THEN 1 ELSE 0
        END) AS post_night_orders

    FROM dbo.dim_experiment e
    LEFT JOIN dbo.fact_orders o
        ON e.customer_id = o.customer_id
        AND o.order_date >= '20260803'
        AND o.order_date < '20261123'

    GROUP BY
        e.customer_id,
        e.experiment_group
),

-- Normalize order volumes by assigned customers
-- including customers who placed no orders.
group_metrics AS (
    SELECT
        experiment_group,
        COUNT(*) AS assigned_customers,

        CAST(AVG(CAST(pre_day_orders AS DECIMAL(19,8)))
            AS DECIMAL(19,8)) AS pre_day_per_user,

        CAST(AVG(CAST(post_day_orders AS DECIMAL(19,8)))
            AS DECIMAL(19,8)) AS post_day_per_user,

        CAST(AVG(CAST(post_night_orders AS DECIMAL(19,8)))
            AS DECIMAL(19,8)) AS night_per_user

    FROM customer_behavior
    GROUP BY experiment_group
),

-- Estimate incremental night demand and daytime demand
-- changes relative to the control group.
experiment_effect AS (
    SELECT
        t.assigned_customers AS treatment_customers,

        t.night_per_user - c.night_per_user
            AS night_lift_per_user,

        (t.post_day_per_user - t.pre_day_per_user) -
        (c.post_day_per_user - c.pre_day_per_user)
            AS day_did_effect

    FROM group_metrics c
    CROSS JOIN group_metrics t

    WHERE c.experiment_group = 'control'
      AND t.experiment_group = 'free_delivery'
),

-- Convert per-user effects into estimated order volumes
-- across the treatment customer population.
order_impact AS (
    SELECT
        treatment_customers,

        night_lift_per_user * treatment_customers
            AS incremental_night_orders,

        day_did_effect * treatment_customers
            AS incremental_day_orders,

        CASE
            WHEN day_did_effect < 0
            THEN ABS(day_did_effect) * treatment_customers
            ELSE 0
        END AS displaced_day_orders

    FROM experiment_effect
)

-- Quantify genuine incremental demand and the share
-- of additional night orders potentially replacing day orders.
SELECT
    treatment_customers,

    ROUND(incremental_night_orders, 2)
        AS incremental_night_orders,

    ROUND(incremental_day_orders, 2)
        AS incremental_day_orders,

    ROUND(displaced_day_orders, 2)
        AS displaced_day_orders,

    ROUND(
        incremental_night_orders + incremental_day_orders, 2
    ) AS net_incremental_orders,

    CASE
        WHEN incremental_night_orders > 0
        THEN ROUND(
            displaced_day_orders * 100.0 /
            incremental_night_orders, 2
        )
        ELSE NULL
    END AS cannibalization_rate_pct

FROM order_impact;





-- Measure daytime and nighttime orders and variable
-- contribution for every assigned customer by customer city.
WITH customer_performance AS (
    SELECT
        c.city,
        e.customer_id,
        e.experiment_group,

        SUM(CASE
            WHEN o.hour_band = 'Day'
             AND o.order_date < '20260928'
            THEN 1 ELSE 0
        END) AS pre_day_orders,

        SUM(CASE
            WHEN o.hour_band = 'Day'
             AND o.order_date >= '20260928'
            THEN 1 ELSE 0
        END) AS post_day_orders,

        SUM(CASE
            WHEN o.hour_band = 'Night'
             AND o.order_date >= '20260928'
            THEN 1 ELSE 0
        END) AS night_orders,

        SUM(CASE
            WHEN o.hour_band = 'Day'
             AND o.order_date < '20260928'
            THEN o.variable_contribution ELSE 0
        END) AS pre_day_contribution,

        SUM(CASE
            WHEN o.hour_band = 'Day'
             AND o.order_date >= '20260928'
            THEN o.variable_contribution ELSE 0
        END) AS post_day_contribution,

        SUM(CASE
            WHEN o.hour_band = 'Night'
             AND o.order_date >= '20260928'
            THEN o.variable_contribution ELSE 0
        END) AS night_contribution

    FROM dbo.dim_experiment e
    JOIN dbo.dim_customer c
        ON e.customer_id = c.customer_id
    LEFT JOIN dbo.vw_order_unit_economics o
        ON e.customer_id = o.customer_id
        AND o.order_date >= '20260803'
        AND o.order_date < '20261123'

    GROUP BY
        c.city,
        e.customer_id,
        e.experiment_group
),

-- Normalize order volumes and contribution by assigned
-- customers for each city and experiment group.
city_metrics AS (
    SELECT
        city,
        experiment_group,
        COUNT(*) AS assigned_customers,

        AVG(CAST(pre_day_orders AS FLOAT))
            AS pre_day_per_user,

        AVG(CAST(post_day_orders AS FLOAT))
            AS post_day_per_user,

        AVG(CAST(night_orders AS FLOAT))
            AS night_per_user,

        AVG(CAST(pre_day_contribution AS FLOAT))
            AS pre_day_cm_per_user,

        AVG(CAST(post_day_contribution AS FLOAT))
            AS post_day_cm_per_user,

        AVG(CAST(night_contribution AS FLOAT))
            AS night_cm_per_user

    FROM customer_performance
    GROUP BY
        city,
        experiment_group
),

-- Compare treatment and control performance within each
-- city to isolate incremental demand and contribution.
city_effect AS (
    SELECT
        t.city,
        c.assigned_customers AS control_customers,
        t.assigned_customers AS treatment_customers,

        t.night_per_user - c.night_per_user
            AS night_order_lift,

        (t.post_day_per_user - t.pre_day_per_user) -
        (c.post_day_per_user - c.pre_day_per_user)
            AS day_order_did,

        t.night_cm_per_user - c.night_cm_per_user
            AS night_cm_lift,

        (t.post_day_cm_per_user - t.pre_day_cm_per_user) -
        (c.post_day_cm_per_user - c.pre_day_cm_per_user)
            AS day_cm_did

    FROM city_metrics c
    JOIN city_metrics t
        ON c.city = t.city

    WHERE c.experiment_group = 'control'
      AND t.experiment_group = 'free_delivery'
),

-- Estimate the total demand and financial effects
-- for the treatment population within each city.
city_impact AS (
    SELECT
        city,
        control_customers,
        treatment_customers,

        night_order_lift * treatment_customers
            AS incremental_night_orders,

        day_order_did * treatment_customers
            AS incremental_day_orders,

        CASE
            WHEN day_order_did < 0
            THEN ABS(day_order_did) * treatment_customers
            ELSE 0
        END AS displaced_day_orders,

        night_cm_lift * treatment_customers
            AS incremental_night_contribution,

        day_cm_did * treatment_customers
            AS incremental_day_contribution,

        night_cm_lift + day_cm_did
            AS net_cm_per_user

    FROM city_effect
)

-- Rank cities by estimated net incremental contribution
-- after accounting for daytime cannibalization.
SELECT
    city,
    control_customers,
    treatment_customers,

    ROUND(incremental_night_orders, 2)
        AS incremental_night_orders,

    ROUND(displaced_day_orders, 2)
        AS displaced_day_orders,

    ROUND(
        incremental_night_orders + incremental_day_orders, 2
    ) AS net_incremental_orders,

    CASE
        WHEN incremental_night_orders > 0
        THEN ROUND(
            displaced_day_orders * 100.0 /
            incremental_night_orders, 2
        )
        ELSE NULL
    END AS cannibalization_rate_pct,

    ROUND(incremental_night_contribution, 2)
        AS incremental_night_contribution,

    ROUND(incremental_day_contribution, 2)
        AS incremental_day_contribution,

    ROUND(
        incremental_night_contribution +
        incremental_day_contribution, 2
    ) AS net_incremental_contribution,

    ROUND(net_cm_per_user, 2)
        AS net_contribution_per_user,

    CASE
        WHEN net_cm_per_user > 0
            THEN 'Positive Financial Impact'
        WHEN net_cm_per_user < 0
            THEN 'Negative Financial Impact'
        ELSE 'Financially Neutral'
    END AS financial_status

FROM city_impact
ORDER BY net_incremental_contribution DESC;


-- Validate customer assignments, order coverage,
-- purchasing classifications and contribution calculations.
WITH validation_checks AS (

    SELECT
        'Duplicate experiment assignments' AS validation_check,
        COUNT(*) - COUNT(DISTINCT customer_id) AS actual_value
    FROM dbo.dim_experiment

    UNION ALL

    SELECT
        'Invalid experiment groups',
        COUNT(*)
    FROM dbo.dim_experiment
    WHERE experiment_group IS NULL
       OR experiment_group NOT IN ('control', 'free_delivery')

    UNION ALL

    SELECT
        'Orders without experiment assignment',
        COUNT(*)
    FROM dbo.fact_orders o
    LEFT JOIN dbo.dim_experiment e
        ON o.customer_id = e.customer_id
    WHERE e.customer_id IS NULL

    UNION ALL

    SELECT
        'Invalid hour-band classifications',
        COUNT(*)
    FROM dbo.fact_orders
    WHERE hour_band IS NULL
       OR hour_band NOT IN ('Day', 'Night')

    UNION ALL

    SELECT
        'Orders without contribution calculations',
        COUNT(*)
    FROM dbo.vw_order_unit_economics
    WHERE variable_contribution IS NULL

    UNION ALL

    SELECT
        'Duplicate orders in unit economics view',
        COUNT(*) - COUNT(DISTINCT order_id)
    FROM dbo.vw_order_unit_economics

    UNION ALL

    SELECT
        'Fact orders missing from unit economics view',
        COUNT(*)
    FROM dbo.fact_orders f
    LEFT JOIN dbo.vw_order_unit_economics v
        ON f.order_id = v.order_id
    WHERE v.order_id IS NULL
)

-- Identify data quality issues that could invalidate
-- cannibalization and financial impact estimates.
SELECT
    validation_check,
    0 AS expected_value,
    actual_value,

    CASE
        WHEN actual_value = 0 THEN 'PASS'
        ELSE 'FAIL'
    END AS validation_status

FROM validation_checks;



-- Measure customer-level purchasing changes across
-- two historical periods and the post-launch period.
WITH customer_metrics AS (
    SELECT
        e.customer_id,
        e.experiment_group,

        SUM(CASE
            WHEN o.hour_band = 'Day'
             AND o.order_date < '20260831'
            THEN 1 ELSE 0
        END) AS early_pre_day_orders,

        SUM(CASE
            WHEN o.hour_band = 'Day'
             AND o.order_date >= '20260831'
             AND o.order_date < '20260928'
            THEN 1 ELSE 0
        END) AS late_pre_day_orders,

        SUM(CASE
            WHEN o.hour_band = 'Day'
             AND o.order_date >= '20260928'
            THEN 1 ELSE 0
        END) AS post_day_orders,

        SUM(CASE
            WHEN o.hour_band = 'Night'
             AND o.order_date >= '20260928'
            THEN 1 ELSE 0
        END) AS post_night_orders,

        SUM(CASE
            WHEN o.order_date < '20260928'
             AND o.hour_band = 'Day'
            THEN o.variable_contribution ELSE 0
        END) AS pre_day_contribution,

        SUM(CASE
            WHEN o.order_date >= '20260928'
            THEN o.variable_contribution ELSE 0
        END) AS post_total_contribution

    FROM dbo.dim_experiment e
    LEFT JOIN dbo.vw_order_unit_economics o
        ON e.customer_id = o.customer_id
        AND o.order_date >= '20260803'
        AND o.order_date < '20261123'

    GROUP BY
        e.customer_id,
        e.experiment_group
),

-- Construct customer-level outcomes for historical trends,
-- daytime demand, nighttime demand and net contribution.
customer_outcomes AS (
    SELECT
        c.customer_id,
        c.experiment_group,
        m.metric,
        m.metric_value

    FROM customer_metrics c

    CROSS APPLY (
        VALUES
        (
            'Historical trend placebo',
            CAST(late_pre_day_orders -
                 early_pre_day_orders AS FLOAT)
        ),
        (
            'Daytime demand DiD',
            CAST(post_day_orders -
                 early_pre_day_orders -
                 late_pre_day_orders AS FLOAT)
        ),
        (
            'Incremental night demand',
            CAST(post_night_orders AS FLOAT)
        ),
        (
            'Net incremental contribution',
            CAST(post_total_contribution -
                 pre_day_contribution AS FLOAT)
        )
    ) m(metric, metric_value)
),

-- Calculate sample sizes, average effects and sample
-- variance independently for both experiment groups.
group_statistics AS (
    SELECT
        metric,
        experiment_group,
        COUNT(*) AS sample_size,
        AVG(metric_value) AS mean_value,
        VAR(metric_value) AS sample_variance

    FROM customer_outcomes
    GROUP BY
        metric,
        experiment_group
),

-- Estimate treatment effects and standard errors
-- without assuming equal variance between groups.
effect_statistics AS (
    SELECT
        t.metric,
        c.mean_value AS control_mean,
        t.mean_value AS treatment_mean,

        t.mean_value - c.mean_value AS estimated_effect,

        SQRT(
            c.sample_variance / c.sample_size +
            t.sample_variance / t.sample_size
        ) AS standard_error

    FROM group_statistics c
    JOIN group_statistics t
        ON c.metric = t.metric

    WHERE c.experiment_group = 'control'
      AND t.experiment_group = 'free_delivery'
)

-- Evaluate estimated effects using large-sample
-- 95% confidence intervals.
SELECT
    metric,

    ROUND(control_mean, 6) AS control_mean,
    ROUND(treatment_mean, 6) AS treatment_mean,
    ROUND(estimated_effect, 6) AS estimated_effect,

    ROUND(
        estimated_effect - 1.96 * standard_error, 6
    ) AS lower_ci_95,

    ROUND(
        estimated_effect + 1.96 * standard_error, 6
    ) AS upper_ci_95,

    CASE
        WHEN standard_error IS NULL OR standard_error = 0
            THEN 'Undefined'

        WHEN ABS(estimated_effect / standard_error) > 1.96
            THEN 'Statistically Significant'

        ELSE 'Not Statistically Significant'
    END AS significance_status

FROM effect_statistics;


