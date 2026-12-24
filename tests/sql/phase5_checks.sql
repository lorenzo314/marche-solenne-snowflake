-- =============================================================================
-- tests/sql/phase5_checks.sql
-- Checks the operations layer: the monitor role, its privileges, the access
-- roles of SOLENNE_ADMIN.MONITORING, the cost and usage views, and the
-- alerts.
--
-- Run as: the installer (ACCOUNTADMIN), after scripts/install.sh:
--   snow sql -c <connection> -f tests/sql/phase5_checks.sql
-- Runs each alert once (EXECUTE ALERT), as a fire drill would. An alert
-- writes to MONITORING.ALERT_LOG only if it fires; on a healthy platform,
-- after the 06:00 load, neither does. Everything else is SHOW and SELECT.
--
-- M09-M11 and M15 read SNOWFLAKE.ACCOUNT_USAGE through the views, which
-- lags by up to 8 hours, and need the daily tasks to have run: on a fresh
-- install they FAIL until the day after. Run the file again then.
--
-- Output: the LAST result is a table with one line per check and a
-- PASS/FAIL column. The alert TASK_FAILED puts "FAIL" in the SHOW output
-- too: look for failed checks with  grep -E '\| FAIL +\|'
-- =============================================================================

USE ROLE solenne_platform_admin;
USE WAREHOUSE solenne_bi_wh;  -- RESULT_SCAN needs a running warehouse
USE SECONDARY ROLES NONE;

-- --- Monitor role -------------------------------------------------------------------------
-- Account privileges: alerts, serverless alerts. Nothing else.
SHOW GRANTS TO ROLE solenne_monitor;
SET qid = LAST_QUERY_ID();
SET m01 = (
    SELECT LISTAGG("privilege", ',') WITHIN GROUP (ORDER BY "privilege")
    FROM TABLE(RESULT_SCAN($qid))
    WHERE "granted_on" = 'ACCOUNT'
);
-- Database roles: two SNOWFLAKE roles (usage history, alert time functions),
-- write MONITORING, read the run logs in OPS. No ANALYTICS or RAW role.
-- Quotes removed: SHOW GRANTS may quote parts of a database role name.
SET m02 = (
    SELECT LISTAGG(role_name, ',') WITHIN GROUP (ORDER BY role_name)
    FROM (
        SELECT UPPER(REPLACE("name", '"', '')) AS role_name
        FROM TABLE(RESULT_SCAN($qid))
        WHERE "granted_on" = 'DATABASE_ROLE' AND "privilege" = 'USAGE'
    )
);
-- No SELECT of its own: the monitor reads through its access roles only.
SET m03 = (
    SELECT COUNT_IF("privilege" = 'SELECT' OR "name" ILIKE 'SOLENNE_ANALYTICS.%' OR "name" ILIKE 'SOLENNE_RAW.%')
    FROM TABLE(RESULT_SCAN($qid))
);

-- --- MONITORING access roles ----------------------------------------------------------------
SHOW GRANTS TO DATABASE ROLE solenne_admin.ar_monitoring_rw;  -- noqa: CP02
SET qid = LAST_QUERY_ID();
SET m04 = (
    SELECT LISTAGG("privilege", ',') WITHIN GROUP (ORDER BY "privilege")
    FROM TABLE(RESULT_SCAN($qid))
    WHERE "granted_on" = 'SCHEMA'
);

-- SELECT on future tables and views, for AR_MONITORING_R.
SHOW FUTURE GRANTS IN SCHEMA solenne_admin.monitoring;
SET qid = LAST_QUERY_ID();
SET m05 = (
    SELECT LISTAGG("privilege" || ' ' || "grant_on", ',') WITHIN GROUP (ORDER BY "grant_on")
    FROM TABLE(RESULT_SCAN($qid))
);

SHOW GRANTS OF DATABASE ROLE solenne_admin.ar_monitoring_rw;
SET qid = LAST_QUERY_ID();
SET m06 = (
    SELECT LISTAGG("grantee_name", ',') WITHIN GROUP (ORDER BY "grantee_name")
    FROM TABLE(RESULT_SCAN($qid))
    WHERE "granted_to" = 'ROLE'
);

-- --- Cost and usage views (13_monitoring.sql) ----------------------------------------------
SHOW VIEWS IN SCHEMA solenne_admin.monitoring;
SET qid = LAST_QUERY_ID();
SET m07 = (
    SELECT LISTAGG("name" || ':' || "owner", ',') WITHIN GROUP (ORDER BY "name")
    FROM TABLE(RESULT_SCAN($qid))
);

SHOW GRANTS TO DATABASE ROLE solenne_admin.ar_monitoring_r;  -- noqa: CP02
SET qid = LAST_QUERY_ID();
SET m08 = (
    SELECT COUNT_IF("privilege" = 'SELECT' AND "granted_on" = 'VIEW')
    FROM TABLE(RESULT_SCAN($qid))
);

-- What the views find for the last days (Paris dates). Serverless alerts
-- are left out of M09: their credits are tiny and appear in ACCOUNT_USAGE up
-- to 3 hours after their first run. M10 needs someone to have opened the
-- dashboard in the last 7 days; QUERY_CREDITS lags by up to 8 hours.
SET today_paris = CONVERT_TIMEZONE('Europe/Paris', CURRENT_TIMESTAMP())::DATE;

SET m09 = (
    SELECT LISTAGG(DISTINCT source, ',') WITHIN GROUP (ORDER BY source)
    FROM solenne_admin.monitoring.daily_credits
    WHERE usage_date >= DATEADD('day', -7, $today_paris) AND credits > 0 AND source <> 'serverless alert'
);

SET m10 = (
    SELECT LISTAGG(DISTINCT workload, ',') WITHIN GROUP (ORDER BY workload)
    FROM solenne_admin.monitoring.query_credits
    WHERE usage_date >= DATEADD('day', -7, $today_paris) AND workload <> 'other'
);

SET m11 = (
    SELECT LISTAGG(DISTINCT task_name, ',') WITHIN GROUP (ORDER BY task_name)
    FROM solenne_admin.monitoring.task_runs
    WHERE run_date >= DATEADD('day', -2, $today_paris) AND state = 'SUCCEEDED'
);

-- Return values (10_tasks.sql, 11_dbt_tasks.sql): the tasks that set one.
SET m15 = (
    SELECT LISTAGG(DISTINCT task_name, ',') WITHIN GROUP (ORDER BY task_name)
    FROM solenne_admin.monitoring.task_runs
    WHERE run_date >= DATEADD('day', -2, $today_paris)
        AND state = 'SUCCEEDED'
        AND TRY_PARSE_JSON(return_value) IS NOT NULL
);

-- --- Alerts --------------------------------------------------------------------------------
SHOW ALERTS IN SCHEMA solenne_admin.monitoring;
SET qid = LAST_QUERY_ID();
-- "warehouse" is empty for a serverless alert.
SET m12 = (
    SELECT LISTAGG(
        "name" || ':' || "owner" || ':' || "state" || ':' || COALESCE(NULLIF("warehouse", ''), 'serverless'),
        ','
    ) WITHIN GROUP (ORDER BY "name")
    FROM TABLE(RESULT_SCAN($qid))
);

SHOW TABLES LIKE 'ALERT_LOG' IN SCHEMA solenne_admin.monitoring;
SET qid = LAST_QUERY_ID();
SET m13 = (SELECT LISTAGG("owner", ',') FROM TABLE(RESULT_SCAN($qid)));

-- Fire drill: run both alerts now. EXECUTE ALERT returns at once and the run
-- happens in the background; wait for it, then read the alert history
-- (no latency, unlike ACCOUNT_USAGE). If M14 shows EXECUTING, run the file
-- again.
SET drill_started_at = CURRENT_TIMESTAMP();
EXECUTE ALERT solenne_admin.monitoring.no_load_today;
EXECUTE ALERT solenne_admin.monitoring.task_failed;
SELECT SYSTEM$WAIT(20);

-- Latest run of each alert first (subquery), then the list: QUALIFY is
-- applied after aggregation, so it cannot sit next to LISTAGG (000979).
SET m14 = (
    SELECT LISTAGG(name || ':' || state, ',') WITHIN GROUP (ORDER BY name)
    FROM (
        SELECT
            name,
            state
        FROM TABLE(solenne_admin.information_schema.alert_history(
            scheduled_time_range_start => DATEADD('minute', -1, $drill_started_at::TIMESTAMP_LTZ),
            scheduled_time_range_end => CURRENT_TIMESTAMP()
        ))
        WHERE database_name = 'SOLENNE_ADMIN'
        QUALIFY ROW_NUMBER() OVER (PARTITION BY name ORDER BY scheduled_time DESC) = 1
    )
);

-- --- Result ------------------------------------------------------------------------------
SELECT
    check_name,
    expected,
    actual,
    IFF(expected = actual, 'PASS', 'FAIL') AS outcome
FROM (
    SELECT
        column1 AS check_name,
        column2::VARCHAR AS expected,
        column3::VARCHAR AS actual
    FROM VALUES
        ('M01 monitor role: account privileges', 'EXECUTE ALERT,EXECUTE MANAGED ALERT', COALESCE($m01, '')),
        (
            'M02 monitor role: database roles',
            'SNOWFLAKE.ALERT_VIEWER,SNOWFLAKE.USAGE_VIEWER,SOLENNE_ADMIN.AR_MONITORING_RW,SOLENNE_ADMIN.AR_OPS_R',
            COALESCE($m02, '')
        ),
        ('M03 monitor role: SELECT grants and data access roles', '0', $m03::VARCHAR),
        ('M04 AR_MONITORING_RW: schema privileges', 'CREATE ALERT,CREATE TABLE,CREATE VIEW', COALESCE($m04, '')),
        ('M05 MONITORING future grants', 'SELECT TABLE,SELECT VIEW', COALESCE($m05, '')),
        ('M06 AR_MONITORING_RW granted to', 'SOLENNE_MONITOR', COALESCE($m06, '')),
        (
            'M07 views and their owner',
            'AI_CREDITS:SOLENNE_MONITOR,DAILY_CREDITS:SOLENNE_MONITOR,QUERY_CREDITS:SOLENNE_MONITOR,TASK_RUNS:SOLENNE_MONITOR',
            COALESCE($m07, '')
        ),
        ('M08 AR_MONITORING_R: SELECT on the views', '4', $m08::VARCHAR),
        ('M09 DAILY_CREDITS: sources, last 7 days', 'compute pool,warehouse', COALESCE($m09, '')),
        ('M10 QUERY_CREDITS: tagged workloads, last 7 days', 'dashboard,dbt', COALESCE($m10, '')),
        (
            'M11 TASK_RUNS: tasks that succeeded, last 2 days',
            'DAILY_GENERATE_FILES,DAILY_LOAD_RAW,DBT_BUILD,DBT_SOURCE_FRESHNESS,DBT_TRIGGER',
            COALESCE($m11, '')
        ),
        (
            'M12 alerts: owner, state, compute',
            'NO_LOAD_TODAY:SOLENNE_MONITOR:started:serverless,TASK_FAILED:SOLENNE_MONITOR:started:serverless',
            COALESCE($m12, '')
        ),
        ('M13 ALERT_LOG owner', 'SOLENNE_MONITOR', COALESCE($m13, '')),
        (
            'M14 fire drill on a healthy platform',
            'NO_LOAD_TODAY:CONDITION_FALSE,TASK_FAILED:CONDITION_FALSE',
            COALESCE($m14, '')
        ),
        (
            'M15 TASK_RUNS: tasks with a JSON return value, last 2 days',
            'DAILY_GENERATE_FILES,DAILY_LOAD_RAW,DBT_TRIGGER',
            COALESCE($m15, '')
        )
)
ORDER BY check_name;
