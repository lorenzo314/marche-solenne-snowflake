-- =============================================================================
-- 01_roles.sql
-- Functional (account) roles, their hierarchy, and the account-level
-- privileges the platform roles need.
--
-- Run as: ACCOUNTADMIN. Idempotent: CREATE OR ALTER ROLE, GRANT is a no-op
-- when the grant already exists.
--
-- Role model (see docs/roles.md):
--   - Users get FUNCTIONAL roles only (this file).
--   - Functional roles get ACCESS roles, which are DATABASE roles defined in
--     each database (04_grants.sql). Database roles are dropped with their
--     database, which keeps the account clean and makes teardown trivial.
--
--   ACCOUNTADMIN
--     └─ SYSADMIN
--          └─ SOLENNE_PLATFORM_ADMIN        owns databases, schemas, warehouses
--               ├─ SOLENNE_LOADER           writes SOLENNE_RAW
--               ├─ SOLENNE_TRANSFORMER      reads RAW, builds SOLENNE_ANALYTICS
--               ├─ SOLENNE_ANALYST          reads CORE + MARTS, PII masked
--               ├─ SOLENNE_REGION_MANAGER   dashboard + MARTS, own region only
--               ├─ SOLENNE_DATA_SCIENTIST   reads CORE, writes SOLENNE_APPS.ML
--               ├─ SOLENNE_DASHBOARD_OWNER  owns the Streamlit app; reads no data
--               │                           itself (caller's rights, 12_dashboard.sql)
--               └─ SOLENNE_MONITOR          owns the alerts and cost views in
--                                           SOLENNE_ADMIN.MONITORING
-- =============================================================================

-- USERADMIN creates and owns roles (Snowflake's recommended split:
-- USERADMIN for users and roles, SECURITYADMIN for grants, SYSADMIN for objects).
USE ROLE useradmin;

CREATE OR ALTER ROLE solenne_platform_admin
    COMMENT = 'Marché Solenne: data platform team. Owns databases, schemas and warehouses.';

CREATE OR ALTER ROLE solenne_loader
    COMMENT = 'Marché Solenne: ingestion. Writes to SOLENNE_RAW only. Used by SVC_LOADER and the load task.';

CREATE OR ALTER ROLE solenne_transformer
    COMMENT = 'Marché Solenne: dbt. Reads SOLENNE_RAW, builds SOLENNE_ANALYTICS. Used by SVC_DBT and the dbt task.';

CREATE OR ALTER ROLE solenne_analyst
    COMMENT = 'Marché Solenne: head-office analysts. Reads CORE and MARTS; customer personal data is masked.';

CREATE OR ALTER ROLE solenne_region_manager
    COMMENT = 'Marché Solenne: regional managers. Sales dashboard and MARTS, rows of their own region only.';

CREATE OR ALTER ROLE solenne_data_scientist
    COMMENT = 'Marché Solenne: data science. Reads CORE, writes SOLENNE_APPS.ML.';

CREATE OR ALTER ROLE solenne_dashboard_owner
    COMMENT = 'Marché Solenne: owns the Streamlit dashboard. No data access of its own: the app queries with the viewer''s rights.';

CREATE OR ALTER ROLE solenne_monitor
    COMMENT = 'Marché Solenne: platform monitoring. Owns the alerts and the cost and usage views in SOLENNE_ADMIN.MONITORING.';

-- Hierarchy: every functional role rolls up to the platform admin role,
-- which rolls up to SYSADMIN, so system administrators keep control of
-- everything the repository creates.
GRANT ROLE solenne_loader TO ROLE solenne_platform_admin;
GRANT ROLE solenne_transformer TO ROLE solenne_platform_admin;
GRANT ROLE solenne_analyst TO ROLE solenne_platform_admin;
GRANT ROLE solenne_region_manager TO ROLE solenne_platform_admin;
GRANT ROLE solenne_data_scientist TO ROLE solenne_platform_admin;
GRANT ROLE solenne_dashboard_owner TO ROLE solenne_platform_admin;
GRANT ROLE solenne_monitor TO ROLE solenne_platform_admin;
GRANT ROLE solenne_platform_admin TO ROLE sysadmin;

-- The installer uses SOLENNE_PLATFORM_ADMIN in the next scripts, so objects
-- are owned by that role and not by ACCOUNTADMIN. An explicit grant makes
-- USE ROLE work whatever the installer's own role setup is.
-- Double quotes keep user names with dots, @ or lower case intact.
SET installer = '"' || CURRENT_USER() || '"';
GRANT ROLE solenne_platform_admin TO USER IDENTIFIER($installer);

-- Account-level privileges can only be granted by ACCOUNTADMIN.
USE ROLE accountadmin;

GRANT CREATE DATABASE ON ACCOUNT TO ROLE solenne_platform_admin;
GRANT CREATE WAREHOUSE ON ACCOUNT TO ROLE solenne_platform_admin;

-- Governance: attach masking policies to the PII tag and row access policies
-- to tables owned by other roles (dbt owns the tables it builds).
GRANT APPLY MASKING POLICY ON ACCOUNT TO ROLE solenne_platform_admin;
GRANT APPLY ROW ACCESS POLICY ON ACCOUNT TO ROLE solenne_platform_admin;
GRANT APPLY TAG ON ACCOUNT TO ROLE solenne_platform_admin;

-- Tasks run with the privileges of their owner role. The loader owns the
-- daily ingestion tasks (10_tasks.sql), the transformer owns the tasks that
-- run dbt; each needs to run its own.
GRANT EXECUTE TASK ON ACCOUNT TO ROLE solenne_loader;
GRANT EXECUTE TASK ON ACCOUNT TO ROLE solenne_transformer;

-- Dashboard (12_dashboard.sql): the Streamlit app runs on a container runtime
-- in a compute pool, and queries with the viewer's privileges ("restricted
-- caller's rights"). The platform admin creates the pool and decides which of
-- the viewer's privileges the app may use (caller grants).
GRANT CREATE COMPUTE POOL ON ACCOUNT TO ROLE solenne_platform_admin;
GRANT MANAGE CALLER GRANTS ON ACCOUNT TO ROLE solenne_platform_admin;

-- Monitoring (13_monitoring.sql). Alerts run with the privileges of their
-- owner role, like tasks, so they get a role of their own rather than the
-- platform admin's: SOLENNE_MONITOR can read the run logs and the account's
-- usage history, and nothing else.
-- EXECUTE MANAGED ALERT: the alerts are serverless (no WAREHOUSE), so no
-- warehouse is resumed for a check that takes a second.
GRANT EXECUTE ALERT ON ACCOUNT TO ROLE solenne_monitor;
GRANT EXECUTE MANAGED ALERT ON ACCOUNT TO ROLE solenne_monitor;

-- SNOWFLAKE database roles instead of IMPORTED PRIVILEGES on the whole
-- SNOWFLAKE database:
--   USAGE_VIEWER  ACCOUNT_USAGE usage history: warehouse and compute pool
--                 metering, query attribution, task and serverless alert
--                 history. (Not QUERY_HISTORY: that needs GOVERNANCE_VIEWER,
--                 which shows the text of every query in the account.)
--   ALERT_VIEWER  SNOWFLAKE.ALERT.SCHEDULED_TIME() and
--                 LAST_SUCCESSFUL_SCHEDULED_TIME(), used in alert conditions.
-- Revoked with the role at teardown (dropping a role removes its grants).
GRANT DATABASE ROLE snowflake.usage_viewer TO ROLE solenne_monitor;
GRANT DATABASE ROLE snowflake.alert_viewer TO ROLE solenne_monitor;
