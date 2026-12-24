-- =============================================================================
-- 13_monitoring.sql
-- Cost and usage views and alerts in SOLENNE_ADMIN.MONITORING, all owned by
-- SOLENNE_MONITOR.
--
--   DAILY_CREDITS   credits per day (Paris) and object: the four warehouses,
--                   the dashboard compute pool, serverless alerts
--   QUERY_CREDITS   warehouse credits of individual queries, per day, user
--                   and query tag: dbt (query_tag solenne_dbt), the dashboard
--   AI_CREDITS      AI credits of the Cortex AI functions (extras/), per day,
--                   query tag, function and model
--   TASK_RUNS       every run of the pipeline tasks: state, duration, error,
--                   return value
--   NO_LOAD_TODAY   alert, 07:30 Paris: no RAW load added rows today
--   TASK_FAILED     alert, 07:30 Paris: a pipeline task failed
--   ALERT_LOG       one row each time an alert fires
--
-- Run as: ACCOUNTADMIN (switches to SOLENNE_MONITOR).
-- Idempotent: the views are replaced (the future grants of 04_grants.sql
-- give AR_MONITORING_R SELECT on them again each time); see below for the
-- alerts and their log.
--
-- Source: SNOWFLAKE.ACCOUNT_USAGE, readable by SOLENNE_MONITOR through the
-- SNOWFLAKE database role USAGE_VIEWER (01_roles.sql). A view runs with the
-- privileges of its owner, so a role reading these views needs no access to
-- the SNOWFLAKE database. ACCOUNT_USAGE has a delay: up to 3 hours for the
-- metering views, 45 minutes for task history, 8 hours for query attribution.
-- Today's figures are therefore incomplete.
--
-- Not shown: storage (a few MB here), cloud services credits (billed only
-- above 10% of the day's warehouse credits; see METERING_DAILY_HISTORY).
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
-- AI_CREDITS: what the Cortex AI functions cost, on top of the warehouse that
-- runs the query. A view of its own, not a source of DAILY_CREDITS: AI credits
-- have their own price, so adding them to warehouse credits would be wrong.
-- The source has no database name; the query tags of this repository (all start
-- with solenne_) tell its queries apart. Empty until extras/review_sentiment.sql
-- has run.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW solenne_admin.monitoring.ai_credits
    COMMENT = 'Marché Solenne: AI credits of Cortex AI functions per Paris day, query tag, function and model. Source ACCOUNT_USAGE. AI credits are not priced like warehouse credits.'
AS
WITH calls AS (
    SELECT
        query_tag,
        function_name,
        model_name,
        query_id,
        credits,
        CONVERT_TIMEZONE('Europe/Paris', start_time)::DATE AS usage_date
    FROM snowflake.account_usage.cortex_ai_functions_usage_history
    WHERE STARTSWITH(query_tag, 'solenne_')
)

SELECT
    usage_date,
    query_tag,
    function_name,
    model_name,
    COUNT(DISTINCT query_id) AS query_count,
    SUM(credits)::NUMBER(38, 9) AS ai_credits
FROM calls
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


-- #############################################################################
-- Alerts
-- #############################################################################
--   NO_LOAD_TODAY  07:30 Paris: no RAW load that added rows today
--   TASK_FAILED    07:30 Paris: a pipeline task failed since the last check
--
-- An alert checks a condition on a schedule and runs its action when the
-- condition returns at least one row. Here the action writes to ALERT_LOG:
-- a trial account has no email integration. In production the action would
-- also call SYSTEM$SEND_SNOWFLAKE_NOTIFICATION.
--
-- Serverless: no WAREHOUSE. Snowflake sizes the compute; the credits show in
-- DAILY_CREDITS (source 'serverless alert'), not under the resource monitor.
-- Owner: SOLENNE_MONITOR. An alert runs with its owner's privileges: it can
-- read the run logs and the usage views, nothing else.
-- The condition and action use the alert functions of the SNOWFLAKE.ALERT
-- schema, which need the database role SNOWFLAKE.ALERT_VIEWER (01_roles.sql):
--   SCHEDULED_TIME()                  when this run was scheduled
--   LAST_SUCCESSFUL_SCHEDULED_TIME()  when the last successful run was
--   GET_CONDITION_QUERY_UUID()        the condition's query, for RESULT_SCAN
--
-- Idempotent: each alert is suspended, brought to the definition below with
-- CREATE OR ALTER (which cannot change the state), then resumed. ALERT_LOG
-- keeps its rows (IF NOT EXISTS + ALTER).
-- To stop the alerts: ALTER ALERT solenne_admin.monitoring.<name> SUSPEND;
-- To run one now:     EXECUTE ALERT solenne_admin.monitoring.<name>;
-- #############################################################################

CREATE TABLE IF NOT EXISTS solenne_admin.monitoring.alert_log (
    logged_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP() COMMENT 'When the alert action ran',
    alert_name VARCHAR NOT NULL COMMENT 'Alert that fired',
    message VARCHAR NOT NULL COMMENT 'What is wrong, in one line',
    details VARIANT COMMENT 'The row of the alert condition that caused it'
)
COMMENT = 'Marché Solenne: one row each time an alert fires (one per failed task run for TASK_FAILED).';

ALTER TABLE solenne_admin.monitoring.alert_log SET
    COMMENT = 'Marché Solenne: one row each time an alert fires (one per failed task run for TASK_FAILED).';

ALTER ALERT IF EXISTS solenne_admin.monitoring.no_load_today SUSPEND;
ALTER ALERT IF EXISTS solenne_admin.monitoring.task_failed SUSPEND;

-- -----------------------------------------------------------------------------
-- NO_LOAD_TODAY: watches the result of the morning load, not the tasks, so it
-- fires whatever the cause: task suspended or failed, warehouse stopped by
-- the resource monitor, generator producing no file.
-- LOAD_RAW_FILES logs every run, also when no new file arrived (0 rows): a
-- load counts only if it added rows. "Today" is the Paris date of the
-- scheduled time, computed explicitly so that it does not depend on the
-- time zone of the alert's session.
-- The aggregate without GROUP BY always returns one row (also on an empty
-- log); HAVING keeps it only when nothing was loaded today.
-- -----------------------------------------------------------------------------
CREATE OR ALTER ALERT solenne_admin.monitoring.no_load_today
    SCHEDULE = 'USING CRON 30 7 * * * Europe/Paris'
    COMMENT = 'Marché Solenne: 07:30 Paris, no RAW load added rows today (the daily load runs at 06:00)'
    IF (EXISTS (
        SELECT
            MAX(run_finished_at) AS last_run_at,
            MAX(IFF(total_rows > 0, run_finished_at, NULL)) AS last_load_with_rows_at
        FROM solenne_admin.ops.raw_load_log
        HAVING COALESCE(
            CONVERT_TIMEZONE('Europe/Paris', MAX(IFF(total_rows > 0, run_finished_at, NULL)))::DATE,
            '1900-01-01'::DATE
        ) < CONVERT_TIMEZONE('Europe/Paris', SNOWFLAKE.ALERT.SCHEDULED_TIME())::DATE
    ))
    THEN
        INSERT INTO solenne_admin.monitoring.alert_log (alert_name, message, details)
        SELECT
            'NO_LOAD_TODAY',
            'No RAW load added rows today. Last load with rows: '
            || COALESCE(TO_VARCHAR(last_load_with_rows_at, 'YYYY-MM-DD HH24:MI TZH:TZM'), 'never'),
            OBJECT_CONSTRUCT(*)
        FROM TABLE(RESULT_SCAN(SNOWFLAKE.ALERT.GET_CONDITION_QUERY_UUID()));

-- -----------------------------------------------------------------------------
-- TASK_FAILED: failed runs of the pipeline tasks, from MONITORING.TASK_RUNS.
-- Each run of the alert looks at a window that starts where the previous
-- successful run stopped, so a failure is reported once. The window ends one
-- hour before the scheduled time: TASK_HISTORY can be 45 minutes late, and
-- a failure must already be visible when its window is checked, or it would
-- fall between two windows. First run: the last 24 hours.
-- -----------------------------------------------------------------------------
CREATE OR ALTER ALERT solenne_admin.monitoring.task_failed
    SCHEDULE = 'USING CRON 30 7 * * * Europe/Paris'
    COMMENT = 'Marché Solenne: 07:30 Paris, a pipeline task failed since the last check'
    IF (EXISTS (
        SELECT
            task_name,
            scheduled_time,
            completed_time,
            error_code,
            error_message
        FROM solenne_admin.monitoring.task_runs
        WHERE state = 'FAILED'
            AND completed_time >= DATEADD(
                'hour', -1,
                COALESCE(
                    SNOWFLAKE.ALERT.LAST_SUCCESSFUL_SCHEDULED_TIME(),
                    DATEADD('day', -1, SNOWFLAKE.ALERT.SCHEDULED_TIME())
                )
            )
            AND completed_time < DATEADD('hour', -1, SNOWFLAKE.ALERT.SCHEDULED_TIME())
    ))
    THEN
        INSERT INTO solenne_admin.monitoring.alert_log (alert_name, message, details)
        SELECT
            'TASK_FAILED',
            'Task ' || task_name || ' failed: ' || COALESCE(error_message, '(no message)'),
            OBJECT_CONSTRUCT(*)
        FROM TABLE(RESULT_SCAN(SNOWFLAKE.ALERT.GET_CONDITION_QUERY_UUID()));

ALTER ALERT solenne_admin.monitoring.no_load_today RESUME;
ALTER ALERT solenne_admin.monitoring.task_failed RESUME;

SHOW ALERTS IN SCHEMA solenne_admin.monitoring;
