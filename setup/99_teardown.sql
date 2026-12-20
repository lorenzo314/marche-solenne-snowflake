-- =============================================================================
-- 99_teardown.sql
-- Removes everything this repository created. IRREVERSIBLE for the data
-- (dropped databases stay recoverable with UNDROP during their retention).
--
-- Run as: ACCOUNTADMIN, through scripts/teardown.sh or directly.
-- Idempotent: every statement uses IF EXISTS.
--
-- The repository changes no account parameter, so nothing needs resetting.
-- (If you ran the optional Cortex step of a later phase, see its file.)
-- =============================================================================

USE ROLE accountadmin;

-- 1. Users first: nobody can sign in while the rest is removed.
DROP USER IF EXISTS demo_analyst;
DROP USER IF EXISTS demo_manager_lyon;
DROP USER IF EXISTS demo_manager_paca;
DROP USER IF EXISTS demo_data_scientist;
DROP USER IF EXISTS svc_loader;
DROP USER IF EXISTS svc_dbt;

-- 2. Databases. Dropping a database also drops its schemas, tables, stage
--    files, tasks, alerts, Streamlit apps and database (access) roles.
--    SOLENNE_ADMIN goes last: its policies and tag may still be attached to
--    columns in the other databases.
DROP DATABASE IF EXISTS solenne_apps;
DROP DATABASE IF EXISTS solenne_analytics;
DROP DATABASE IF EXISTS solenne_raw;
DROP DATABASE IF EXISTS solenne_admin;

-- 3. Dashboard infrastructure (12_dashboard.sql). The app itself went with
--    SOLENNE_APPS; STOP ALL ends anything still running on the pool so that
--    it can be dropped.
ALTER COMPUTE POOL IF EXISTS solenne_dashboard_pool STOP ALL;
DROP COMPUTE POOL IF EXISTS solenne_dashboard_pool;
DROP EXTERNAL ACCESS INTEGRATION IF EXISTS solenne_pypi_eai;

-- 4. Warehouses, then the resource monitor that capped them.
DROP WAREHOUSE IF EXISTS solenne_load_wh;
DROP WAREHOUSE IF EXISTS solenne_transform_wh;
DROP WAREHOUSE IF EXISTS solenne_bi_wh;
DROP WAREHOUSE IF EXISTS solenne_ds_wh;
DROP RESOURCE MONITOR IF EXISTS solenne_monthly_rm;

-- 5. Functional roles. Dropping a role also removes its grants (including
--    the grant of SOLENNE_PLATFORM_ADMIN to the installer and to SYSADMIN,
--    and the caller grants of the dashboard owner) and the account-level
--    privileges given in 01_roles.sql.
DROP ROLE IF EXISTS solenne_loader;
DROP ROLE IF EXISTS solenne_transformer;
DROP ROLE IF EXISTS solenne_analyst;
DROP ROLE IF EXISTS solenne_region_manager;
DROP ROLE IF EXISTS solenne_data_scientist;
DROP ROLE IF EXISTS solenne_dashboard_owner;
DROP ROLE IF EXISTS solenne_platform_admin;

-- 6. Check: each query must return 0.
SHOW USERS;
SELECT COUNT(*) AS remaining_users
FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
WHERE "name" IN (
    'DEMO_ANALYST', 'DEMO_MANAGER_LYON', 'DEMO_MANAGER_PACA',
    'DEMO_DATA_SCIENTIST', 'SVC_LOADER', 'SVC_DBT'
);

SHOW DATABASES LIKE 'SOLENNE%';
SELECT COUNT(*) AS remaining_databases FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));

SHOW COMPUTE POOLS LIKE 'SOLENNE%';
SELECT COUNT(*) AS remaining_compute_pools FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));

SHOW INTEGRATIONS LIKE 'SOLENNE%';
SELECT COUNT(*) AS remaining_integrations FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));

SHOW WAREHOUSES LIKE 'SOLENNE%';
SELECT COUNT(*) AS remaining_warehouses FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));

SHOW RESOURCE MONITORS LIKE 'SOLENNE%';
SELECT COUNT(*) AS remaining_resource_monitors FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));

SHOW ROLES LIKE 'SOLENNE%';
SELECT COUNT(*) AS remaining_roles FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));
