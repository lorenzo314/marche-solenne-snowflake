-- =============================================================================
-- tests/sql/phase5_checks.sql
-- Checks the operations layer: the monitor role, its privileges, and the
-- access roles of SOLENNE_ADMIN.MONITORING.
--
-- Run as: the installer (ACCOUNTADMIN), after scripts/install.sh:
--   snow sql -c <connection> -f tests/sql/phase5_checks.sql
-- Read only: SHOW and SELECT.
--
-- Output: the LAST result is a table with one line per check and a
-- PASS/FAIL column.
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
        ('M06 AR_MONITORING_RW granted to', 'SOLENNE_MONITOR', COALESCE($m06, ''))
)
ORDER BY check_name;
