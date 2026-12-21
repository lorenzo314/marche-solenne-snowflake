-- =============================================================================
-- 13_monitoring.sql
-- Cost and usage views in SOLENNE_ADMIN.MONITORING, owned by SOLENNE_MONITOR.
--
--   DAILY_CREDITS   credits per day (Paris) and object: the four warehouses,
--                   the dashboard compute pool, serverless alerts
--   QUERY_CREDITS   warehouse credits of individual queries, per day, user
--                   and query tag: dbt (query_tag solenne_dbt), the dashboard
--   TASK_RUNS       every run of the pipeline tasks: state, duration, error,
--                   return value
--
-- Run as: ACCOUNTADMIN (switches to SOLENNE_MONITOR).
-- Idempotent: the views are replaced; the future grants of 04_grants.sql give
-- AR_MONITORING_R SELECT on them again each time.
--
-- Source: SNOWFLAKE.ACCOUNT_USAGE, readable by SOLENNE_MONITOR through the
-- SNOWFLAKE database role USAGE_VIEWER (01_roles.sql). A view runs with the
-- privileges of its owner, so a role reading these views needs no access to
-- the SNOWFLAKE database. ACCOUNT_USAGE has a delay: up to 3 hours for the
-- metering views, 45 minutes for task history, 8 hours for query attribution.
-- Today's figures are therefore incomplete.
--
-- Not shown: storage (a few MB here), cloud services credits (billed only
-- above 10% of the day's warehouse credits; see METERING_DAILY_HISTORY),
-- Cortex AI (phase 6).
--
-- Every view keeps SOLENNE objects only: the account may hold other work.
-- Days are Paris days, whatever the session time zone.
-- =============================================================================

USE ROLE solenne_monitor;
USE SECONDARY ROLES NONE;

-- -----------------------------------------------------------------------------
-- DAILY_CREDITS: the bill, per day and object.
-- Each source view reports hourly credits; the hour is assigned to the Paris
-- day it starts in. CREDITS_USED of SERVERLESS_ALERT_HISTORY is a VARCHAR,
-- hence the cast.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW solenne_admin.monitoring.daily_credits
    COMMENT = 'Marché Solenne: credits per Paris day and object (warehouses, dashboard compute pool, serverless alerts). Source ACCOUNT_USAGE, up to 3 hours late.'
AS
WITH hourly AS (
    SELECT
        CONVERT_TIMEZONE('Europe/Paris', start_time)::DATE AS usage_date,
        'warehouse' AS source,
        warehouse_name AS object_name,
        credits_used_compute AS credits
    FROM snowflake.account_usage.warehouse_metering_history
    WHERE STARTSWITH(warehouse_name, 'SOLENNE_')

    UNION ALL

    SELECT
        CONVERT_TIMEZONE('Europe/Paris', start_time)::DATE AS usage_date,
        'compute pool' AS source,
        compute_pool_name AS object_name,
        credits_used AS credits
    FROM snowflake.account_usage.snowpark_container_services_history
    WHERE STARTSWITH(compute_pool_name, 'SOLENNE_')

    UNION ALL

    SELECT
        CONVERT_TIMEZONE('Europe/Paris', start_time)::DATE AS usage_date,
        'serverless alert' AS source,
        alert_name AS object_name,
        credits_used::NUMBER(38, 9) AS credits
    FROM snowflake.account_usage.serverless_alert_history
    WHERE database_name = 'SOLENNE_ADMIN'
)

SELECT
    usage_date,
    source,
    object_name,
    SUM(credits)::NUMBER(38, 6) AS credits
FROM hourly
GROUP BY ALL;

-- -----------------------------------------------------------------------------
-- QUERY_CREDITS: who and what used the warehouses.
-- QUERY_ATTRIBUTION_HISTORY splits a warehouse's credits between the queries
-- that ran on it. It leaves out queries of about 100 ms or less and the idle
-- time before auto-suspend, so its total is below DAILY_CREDITS.
-- WORKLOAD names the query tags set by this repository:
--   solenne_dbt        dbt models and tests (dbt/dbt_project.yml)
--   solenne_dashboard  the Streamlit dashboard, per viewer (dashboard/common.py)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW solenne_admin.monitoring.query_credits
    COMMENT = 'Marché Solenne: warehouse credits of queries per Paris day, warehouse, user and query tag. Source ACCOUNT_USAGE, up to 8 hours late; queries under ~100 ms and idle time not included.'
AS
WITH queries AS (
    SELECT
        warehouse_name,
        user_name,
        query_tag,
        CONVERT_TIMEZONE('Europe/Paris', start_time)::DATE AS usage_date,
        CASE query_tag
            WHEN 'solenne_dbt' THEN 'dbt'
            WHEN 'solenne_dashboard' THEN 'dashboard'
            ELSE 'other'
        END AS workload,
        credits_attributed_compute + COALESCE(credits_used_query_acceleration, 0) AS credits
    FROM snowflake.account_usage.query_attribution_history
    WHERE STARTSWITH(warehouse_name, 'SOLENNE_')
)

SELECT
    usage_date,
    warehouse_name,
    user_name,
    query_tag,
    workload,
    COUNT(*) AS query_count,
    SUM(credits)::NUMBER(38, 6) AS credits
FROM queries
GROUP BY ALL;

-- -----------------------------------------------------------------------------
-- TASK_RUNS: one row per run of a task in SOLENNE_ADMIN.
-- States: SUCCEEDED, FAILED (timeouts included), CANCELLED, SKIPPED (DBT_TRIGGER
-- when the load-log stream is empty). Runs in progress are not in
-- ACCOUNT_USAGE.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW solenne_admin.monitoring.task_runs
    COMMENT = 'Marché Solenne: runs of the pipeline tasks (state, duration, error, return value). Source ACCOUNT_USAGE, up to 45 minutes late.'
AS
WITH runs AS (
    SELECT
        name AS task_name,
        state,
        scheduled_time,
        query_start_time,
        completed_time,
        return_value,
        error_code,
        error_message,
        attempt_number,
        graph_run_group_id,
        query_id,
        CONVERT_TIMEZONE('Europe/Paris', scheduled_time)::DATE AS run_date,
        DATEDIFF('second', query_start_time, completed_time) AS duration_s
    FROM snowflake.account_usage.task_history
    WHERE database_name = 'SOLENNE_ADMIN'
)

SELECT
    run_date,
    task_name,
    state,
    scheduled_time,
    query_start_time,
    completed_time,
    duration_s,
    return_value,
    error_code,
    error_message,
    attempt_number,
    graph_run_group_id,
    query_id
FROM runs;

SHOW VIEWS IN SCHEMA solenne_admin.monitoring;
