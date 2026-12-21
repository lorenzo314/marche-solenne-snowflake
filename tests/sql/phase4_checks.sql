-- =============================================================================
-- tests/sql/phase4_checks.sql
-- Checks the dashboard: the app, its runtime and PyPI repository, the compute
-- pool, the owner role (no data access of its own), the caller grants, and
-- who can open the app and run its queries.
--
-- Run as: the installer (ACCOUNTADMIN), after scripts/install.sh (or after
-- 12_dashboard.sql and scripts/deploy_dashboard.sh):
--   snow sql -c <connection> -f tests/sql/phase4_checks.sql
-- Read only: SHOW, DESCRIBE and SELECT.
--
-- What a viewer sees INSIDE the app cannot be checked from SQL: see the
-- manual test in docs/security_demo.md.
--
-- Output: the LAST result is a table with one line per check and a
-- PASS/FAIL column.
--
-- Some SHOW / DESCRIBE columns are read with OBJECT_CONSTRUCT(*):"column",
-- which gives NULL (a FAIL with an empty value) instead of an error if
-- Snowflake renames a column.
-- =============================================================================

USE ROLE solenne_platform_admin;
USE WAREHOUSE solenne_bi_wh;  -- RESULT_SCAN needs a running warehouse
USE SECONDARY ROLES NONE;

-- --- The app ------------------------------------------------------------------------
SHOW STREAMLITS IN SCHEMA solenne_apps.dashboards;
SET qid = LAST_QUERY_ID();
SET s01 = (
    SELECT LISTAGG(
        OBJECT_CONSTRUCT(*):"name"::VARCHAR || ':' || OBJECT_CONSTRUCT(*):"owner"::VARCHAR
        || ':' || OBJECT_CONSTRUCT(*):"query_warehouse"::VARCHAR,
        ','
    )
    FROM TABLE(RESULT_SCAN($qid))
);
-- Attached by scripts/deploy_dashboard.sh. Shown by SHOW STREAMLITS
-- (column artifact_repositories), not by DESCRIBE STREAMLIT.
-- (OBJECT_CONSTRUCT(*) is allowed in a SELECT list only: hence the subquery.)
SET s03 = (
    SELECT IFF(
        CONTAINS(UPPER(app:"artifact_repositories"::VARCHAR), 'PYPI_SHARED_REPOSITORY'),
        'true', 'false'
    )
    FROM (SELECT OBJECT_CONSTRUCT(*) AS app FROM TABLE(RESULT_SCAN($qid)))
    WHERE app:"name"::VARCHAR = 'SOLENNE_DASHBOARD'
);

DESCRIBE STREAMLIT solenne_apps.dashboards.solenne_dashboard;
SET qid = LAST_QUERY_ID();
SET s02 = (
    SELECT UPPER(
        OBJECT_CONSTRUCT(*):"runtime_name"::VARCHAR || ':' || OBJECT_CONSTRUCT(*):"compute_pool"::VARCHAR
    )
    FROM TABLE(RESULT_SCAN($qid))
);

-- --- Compute pool ---------------------------------------------------------------------
SHOW COMPUTE POOLS LIKE 'SOLENNE_DASHBOARD_POOL';
SET qid = LAST_QUERY_ID();
SET s04 = (
    SELECT LISTAGG(
        "instance_family" || ':' || "min_nodes" || ':' || "max_nodes" || ':' || "auto_suspend_secs" || ':' || "owner",
        ','
    )
    FROM TABLE(RESULT_SCAN($qid))
);

-- --- Owner role: no data access of its own ---------------------------------------------
-- No SELECT grant and no ANALYTICS access role: the app's own connection
-- cannot read any data; only the viewer's privileges can. Besides the app,
-- the role owns the stage the Snowflake CLI uploads the app files to, and
-- uses the Snowpark Container Services service the app runs as.
SHOW GRANTS TO ROLE solenne_dashboard_owner;
SET qid = LAST_QUERY_ID();
SET s05 = (
    SELECT COUNT_IF("privilege" = 'SELECT' OR "name" ILIKE 'SOLENNE_ANALYTICS.%')
    FROM TABLE(RESULT_SCAN($qid))
);
SET s06 = (
    SELECT LISTAGG(grant_kind, ',') WITHIN GROUP (ORDER BY grant_kind)
    FROM (SELECT DISTINCT "privilege" || ' ' || "granted_on" AS grant_kind FROM TABLE(RESULT_SCAN($qid)))
);

-- --- Caller grants: database and schema USAGE, SELECT on the mart tables,
-- USAGE on the BI warehouse (12_dashboard.sql) ---------------------------------------
SHOW CALLER GRANTS TO ROLE solenne_dashboard_owner;
SET qid = LAST_QUERY_ID();
SET s07 = (SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid)));

-- --- Who can open the app ------------------------------------------------------------
SHOW GRANTS ON STREAMLIT solenne_apps.dashboards.solenne_dashboard;
SET qid = LAST_QUERY_ID();
SET s08 = (
    SELECT COUNT_IF("privilege" = 'USAGE' AND "grantee_name" ILIKE '%AR_DASHBOARDS_R')
    FROM TABLE(RESULT_SCAN($qid))
);

SHOW GRANTS OF DATABASE ROLE solenne_apps.ar_dashboards_r;
SET qid = LAST_QUERY_ID();
SET s09 = (
    SELECT LISTAGG("grantee_name", ',') WITHIN GROUP (ORDER BY "grantee_name")
    FROM TABLE(RESULT_SCAN($qid))
    WHERE "granted_to" = 'ROLE'
);

-- --- Who can run its queries on the BI warehouse ---------------------------------------
SHOW GRANTS ON WAREHOUSE solenne_bi_wh;
SET qid = LAST_QUERY_ID();
SET s10 = (
    SELECT LISTAGG("grantee_name", ',') WITHIN GROUP (ORDER BY "grantee_name")
    FROM TABLE(RESULT_SCAN($qid))
    WHERE "privilege" = 'USAGE'
);

-- --- Account privileges the dashboard needs ---------------------------------------------
SHOW GRANTS TO ROLE solenne_platform_admin;
SET qid = LAST_QUERY_ID();
SET s11 = (
    SELECT LISTAGG("privilege", ',') WITHIN GROUP (ORDER BY "privilege")
    FROM TABLE(RESULT_SCAN($qid))
    WHERE "granted_on" = 'ACCOUNT' AND "privilege" IN ('CREATE COMPUTE POOL', 'MANAGE CALLER GRANTS')
);

-- Snowflake's shared PyPI repository: usable by everyone through PUBLIC.
SHOW GRANTS TO ROLE public;
SET qid = LAST_QUERY_ID();
SET s12 = (
    SELECT COUNT(*)
    FROM TABLE(RESULT_SCAN($qid))
    WHERE "name" ILIKE '%PYPI_REPOSITORY_USER'
);

-- --- A data scientist's queries run on the BI warehouse (as in the app) -------------------
USE ROLE solenne_data_scientist;
USE WAREHOUSE solenne_bi_wh;
USE SECONDARY ROLES NONE;
SET s13 = (SELECT COUNT(DISTINCT region) FROM solenne_analytics.marts.daily_store_sales);
USE ROLE solenne_platform_admin;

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
        (
            'S01 app: name, owner, query warehouse',
            'SOLENNE_DASHBOARD:SOLENNE_DASHBOARD_OWNER:SOLENNE_BI_WH',
            COALESCE($s01, '')
        ),
        (
            'S02 app: runtime, compute pool',
            'SYSTEM$ST_CONTAINER_RUNTIME_PY3_11:SOLENNE_DASHBOARD_POOL',
            COALESCE($s02, '')
        ),
        ('S03 app: PyPI repository attached', 'true', COALESCE($s03, '')),
        ('S04 compute pool: family, nodes, suspend, owner', 'CPU_X64_XS:1:1:300:SOLENNE_PLATFORM_ADMIN', COALESCE($s04, '')),
        ('S05 owner role: SELECT grants and ANALYTICS access roles', '0', $s05::VARCHAR),
        (
            'S06 owner role: privileges',
            'MONITOR COMPUTE_POOL,MONITOR SERVICE,OWNERSHIP STAGE,OWNERSHIP STREAMLIT,USAGE COMPUTE_POOL,'
            || 'USAGE DATABASE_ROLE,USAGE SERVICE,USAGE SERVICE ROLE,USAGE WAREHOUSE',
            COALESCE($s06, '')
        ),
        ('S07 owner role: caller grants', '4', $s07::VARCHAR),
        ('S08 app: USAGE for AR_DASHBOARDS_R', '1', $s08::VARCHAR),
        (
            'S09 roles that can open the app',
            'SOLENNE_ANALYST,SOLENNE_DATA_SCIENTIST,SOLENNE_REGION_MANAGER',
            COALESCE($s09, '')
        ),
        (
            'S10 roles with USAGE on the BI warehouse',
            'SOLENNE_ANALYST,SOLENNE_DASHBOARD_OWNER,SOLENNE_DATA_SCIENTIST,SOLENNE_REGION_MANAGER',
            COALESCE($s10, '')
        ),
        (
            'S11 platform admin account privileges',
            'CREATE COMPUTE POOL,MANAGE CALLER GRANTS',
            COALESCE($s11, '')
        ),
        ('S12 PUBLIC can use the PyPI repository', '1', $s12::VARCHAR),
        ('S13 DATA_SCIENTIST on the BI warehouse: regions seen', '12', $s13::VARCHAR)
)
ORDER BY check_name;
