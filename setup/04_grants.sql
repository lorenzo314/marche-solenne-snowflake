-- =============================================================================
-- 04_grants.sql
-- Access roles (database roles, one read and one read-write per schema),
-- their privileges, and which functional role gets which access role.
--
-- Run as: SOLENNE_PLATFORM_ADMIN. As owner of the databases and of the
-- managed-access schemas, it may create database roles and define future
-- grants without MANAGE GRANTS.
-- Idempotent: CREATE OR ALTER DATABASE ROLE, GRANT is a no-op when it exists.
--
-- Naming: <database>.AR_<SCHEMA>_R / AR_<SCHEMA>_RW. Each _RW role includes
-- the matching _R role. "ALL" grants cover existing objects, "FUTURE" grants
-- cover objects created later (by dbt, the loader, deployments).
--
-- Matrix (functional role -> access roles):
--   LOADER          RAW: LANDING_RW, POS_RW, MASTER_RW, FEEDBACK_RW
--                   ADMIN: OPS_RW
--   TRANSFORMER     RAW: POS_R, MASTER_R, FEEDBACK_R
--                   ANALYTICS: STAGING_RW, CORE_RW, MARTS_RW
--                   ADMIN: OPS_RW
--   ANALYST         ANALYTICS: CORE_R, MARTS_R   APPS: DASHBOARDS_R
--   REGION_MANAGER  ANALYTICS: MARTS_R           APPS: DASHBOARDS_R
--   DATA_SCIENTIST  ANALYTICS: CORE_R, MARTS_R   APPS: DASHBOARDS_R, ML_RW
--   DASHBOARD_OWNER APPS: DASHBOARDS_RW (no data access role: see 12_dashboard.sql)
--   MONITOR         ADMIN: MONITORING_RW, OPS_R
-- =============================================================================

USE ROLE solenne_platform_admin;

-- #############################################################################
-- SOLENNE_RAW
-- RW means append: INSERT only. No UPDATE, DELETE or TRUNCATE: RAW keeps the
-- data exactly as it was received.
-- #############################################################################

-- --- LANDING: stage and file formats ----------------------------------------
CREATE OR ALTER DATABASE ROLE solenne_raw.ar_landing_r
    COMMENT = 'Read files from the landing stage, use the file formats';
CREATE OR ALTER DATABASE ROLE solenne_raw.ar_landing_rw
    COMMENT = 'Read and write files in the landing stage';
GRANT DATABASE ROLE solenne_raw.ar_landing_r TO DATABASE ROLE solenne_raw.ar_landing_rw;

GRANT USAGE ON DATABASE solenne_raw TO DATABASE ROLE solenne_raw.ar_landing_r;
GRANT USAGE ON SCHEMA solenne_raw.landing TO DATABASE ROLE solenne_raw.ar_landing_r;
GRANT READ ON ALL STAGES IN SCHEMA solenne_raw.landing TO DATABASE ROLE solenne_raw.ar_landing_r;
GRANT READ ON FUTURE STAGES IN SCHEMA solenne_raw.landing TO DATABASE ROLE solenne_raw.ar_landing_r;
GRANT USAGE ON ALL FILE FORMATS IN SCHEMA solenne_raw.landing TO DATABASE ROLE solenne_raw.ar_landing_r;
GRANT USAGE ON FUTURE FILE FORMATS IN SCHEMA solenne_raw.landing TO DATABASE ROLE solenne_raw.ar_landing_r;

-- Snowflake checks stage privileges per grantee: WRITE is refused unless the
-- same role also holds READ directly (inheriting it from ar_landing_r is not
-- enough). Hence READ and WRITE together in one statement.
GRANT READ, WRITE ON ALL STAGES IN SCHEMA solenne_raw.landing TO DATABASE ROLE solenne_raw.ar_landing_rw;
GRANT READ, WRITE ON FUTURE STAGES IN SCHEMA solenne_raw.landing TO DATABASE ROLE solenne_raw.ar_landing_rw;

-- --- POS ---------------------------------------------------------------------
CREATE OR ALTER DATABASE ROLE solenne_raw.ar_pos_r COMMENT = 'Read SOLENNE_RAW.POS';
CREATE OR ALTER DATABASE ROLE solenne_raw.ar_pos_rw COMMENT = 'Read and append to SOLENNE_RAW.POS';
GRANT DATABASE ROLE solenne_raw.ar_pos_r TO DATABASE ROLE solenne_raw.ar_pos_rw;

GRANT USAGE ON DATABASE solenne_raw TO DATABASE ROLE solenne_raw.ar_pos_r;
GRANT USAGE ON SCHEMA solenne_raw.pos TO DATABASE ROLE solenne_raw.ar_pos_r;
GRANT SELECT ON ALL TABLES IN SCHEMA solenne_raw.pos TO DATABASE ROLE solenne_raw.ar_pos_r;
GRANT SELECT ON FUTURE TABLES IN SCHEMA solenne_raw.pos TO DATABASE ROLE solenne_raw.ar_pos_r;
GRANT SELECT ON ALL VIEWS IN SCHEMA solenne_raw.pos TO DATABASE ROLE solenne_raw.ar_pos_r;
GRANT SELECT ON FUTURE VIEWS IN SCHEMA solenne_raw.pos TO DATABASE ROLE solenne_raw.ar_pos_r;

GRANT INSERT ON ALL TABLES IN SCHEMA solenne_raw.pos TO DATABASE ROLE solenne_raw.ar_pos_rw;
GRANT INSERT ON FUTURE TABLES IN SCHEMA solenne_raw.pos TO DATABASE ROLE solenne_raw.ar_pos_rw;

-- --- MASTER ------------------------------------------------------------------
CREATE OR ALTER DATABASE ROLE solenne_raw.ar_master_r COMMENT = 'Read SOLENNE_RAW.MASTER';
CREATE OR ALTER DATABASE ROLE solenne_raw.ar_master_rw COMMENT = 'Read and append to SOLENNE_RAW.MASTER';
GRANT DATABASE ROLE solenne_raw.ar_master_r TO DATABASE ROLE solenne_raw.ar_master_rw;

GRANT USAGE ON DATABASE solenne_raw TO DATABASE ROLE solenne_raw.ar_master_r;
GRANT USAGE ON SCHEMA solenne_raw.master TO DATABASE ROLE solenne_raw.ar_master_r;
GRANT SELECT ON ALL TABLES IN SCHEMA solenne_raw.master TO DATABASE ROLE solenne_raw.ar_master_r;
GRANT SELECT ON FUTURE TABLES IN SCHEMA solenne_raw.master TO DATABASE ROLE solenne_raw.ar_master_r;
GRANT SELECT ON ALL VIEWS IN SCHEMA solenne_raw.master TO DATABASE ROLE solenne_raw.ar_master_r;
GRANT SELECT ON FUTURE VIEWS IN SCHEMA solenne_raw.master TO DATABASE ROLE solenne_raw.ar_master_r;

GRANT INSERT ON ALL TABLES IN SCHEMA solenne_raw.master TO DATABASE ROLE solenne_raw.ar_master_rw;
GRANT INSERT ON FUTURE TABLES IN SCHEMA solenne_raw.master TO DATABASE ROLE solenne_raw.ar_master_rw;

-- --- FEEDBACK ----------------------------------------------------------------
CREATE OR ALTER DATABASE ROLE solenne_raw.ar_feedback_r COMMENT = 'Read SOLENNE_RAW.FEEDBACK';
CREATE OR ALTER DATABASE ROLE solenne_raw.ar_feedback_rw COMMENT = 'Read and append to SOLENNE_RAW.FEEDBACK';
GRANT DATABASE ROLE solenne_raw.ar_feedback_r TO DATABASE ROLE solenne_raw.ar_feedback_rw;

GRANT USAGE ON DATABASE solenne_raw TO DATABASE ROLE solenne_raw.ar_feedback_r;
GRANT USAGE ON SCHEMA solenne_raw.feedback TO DATABASE ROLE solenne_raw.ar_feedback_r;
GRANT SELECT ON ALL TABLES IN SCHEMA solenne_raw.feedback TO DATABASE ROLE solenne_raw.ar_feedback_r;
GRANT SELECT ON FUTURE TABLES IN SCHEMA solenne_raw.feedback TO DATABASE ROLE solenne_raw.ar_feedback_r;
GRANT SELECT ON ALL VIEWS IN SCHEMA solenne_raw.feedback TO DATABASE ROLE solenne_raw.ar_feedback_r;
GRANT SELECT ON FUTURE VIEWS IN SCHEMA solenne_raw.feedback TO DATABASE ROLE solenne_raw.ar_feedback_r;

GRANT INSERT ON ALL TABLES IN SCHEMA solenne_raw.feedback TO DATABASE ROLE solenne_raw.ar_feedback_rw;
GRANT INSERT ON FUTURE TABLES IN SCHEMA solenne_raw.feedback TO DATABASE ROLE solenne_raw.ar_feedback_rw;


-- #############################################################################
-- SOLENNE_ANALYTICS
-- RW means "can build models": CREATE TABLE / CREATE VIEW. The transformer
-- role owns what it builds (dbt replaces and merges its own tables); readers
-- get SELECT through the future grants of the _R roles.
-- #############################################################################

-- --- STAGING -----------------------------------------------------------------
CREATE OR ALTER DATABASE ROLE solenne_analytics.ar_staging_r COMMENT = 'Read dbt staging views';
CREATE OR ALTER DATABASE ROLE solenne_analytics.ar_staging_rw COMMENT = 'Build dbt staging models';
GRANT DATABASE ROLE solenne_analytics.ar_staging_r TO DATABASE ROLE solenne_analytics.ar_staging_rw;

GRANT USAGE ON DATABASE solenne_analytics TO DATABASE ROLE solenne_analytics.ar_staging_r;
GRANT USAGE ON SCHEMA solenne_analytics.staging TO DATABASE ROLE solenne_analytics.ar_staging_r;
GRANT SELECT ON ALL TABLES IN SCHEMA solenne_analytics.staging TO DATABASE ROLE solenne_analytics.ar_staging_r;
GRANT SELECT ON FUTURE TABLES IN SCHEMA solenne_analytics.staging TO DATABASE ROLE solenne_analytics.ar_staging_r;
GRANT SELECT ON ALL VIEWS IN SCHEMA solenne_analytics.staging TO DATABASE ROLE solenne_analytics.ar_staging_r;
GRANT SELECT ON FUTURE VIEWS IN SCHEMA solenne_analytics.staging TO DATABASE ROLE solenne_analytics.ar_staging_r;

GRANT CREATE TABLE, CREATE VIEW ON SCHEMA solenne_analytics.staging
    TO DATABASE ROLE solenne_analytics.ar_staging_rw;

-- --- CORE --------------------------------------------------------------------
CREATE OR ALTER DATABASE ROLE solenne_analytics.ar_core_r COMMENT = 'Read dbt core facts and dimensions';
CREATE OR ALTER DATABASE ROLE solenne_analytics.ar_core_rw COMMENT = 'Build dbt core models';
GRANT DATABASE ROLE solenne_analytics.ar_core_r TO DATABASE ROLE solenne_analytics.ar_core_rw;

GRANT USAGE ON DATABASE solenne_analytics TO DATABASE ROLE solenne_analytics.ar_core_r;
GRANT USAGE ON SCHEMA solenne_analytics.core TO DATABASE ROLE solenne_analytics.ar_core_r;
GRANT SELECT ON ALL TABLES IN SCHEMA solenne_analytics.core TO DATABASE ROLE solenne_analytics.ar_core_r;
GRANT SELECT ON FUTURE TABLES IN SCHEMA solenne_analytics.core TO DATABASE ROLE solenne_analytics.ar_core_r;
GRANT SELECT ON ALL VIEWS IN SCHEMA solenne_analytics.core TO DATABASE ROLE solenne_analytics.ar_core_r;
GRANT SELECT ON FUTURE VIEWS IN SCHEMA solenne_analytics.core TO DATABASE ROLE solenne_analytics.ar_core_r;

GRANT CREATE TABLE, CREATE VIEW ON SCHEMA solenne_analytics.core
    TO DATABASE ROLE solenne_analytics.ar_core_rw;

-- --- MARTS -------------------------------------------------------------------
CREATE OR ALTER DATABASE ROLE solenne_analytics.ar_marts_r COMMENT = 'Read dbt marts (reporting tables)';
CREATE OR ALTER DATABASE ROLE solenne_analytics.ar_marts_rw COMMENT = 'Build dbt marts';
GRANT DATABASE ROLE solenne_analytics.ar_marts_r TO DATABASE ROLE solenne_analytics.ar_marts_rw;

GRANT USAGE ON DATABASE solenne_analytics TO DATABASE ROLE solenne_analytics.ar_marts_r;
GRANT USAGE ON SCHEMA solenne_analytics.marts TO DATABASE ROLE solenne_analytics.ar_marts_r;
GRANT SELECT ON ALL TABLES IN SCHEMA solenne_analytics.marts TO DATABASE ROLE solenne_analytics.ar_marts_r;
GRANT SELECT ON FUTURE TABLES IN SCHEMA solenne_analytics.marts TO DATABASE ROLE solenne_analytics.ar_marts_r;
GRANT SELECT ON ALL VIEWS IN SCHEMA solenne_analytics.marts TO DATABASE ROLE solenne_analytics.ar_marts_r;
GRANT SELECT ON FUTURE VIEWS IN SCHEMA solenne_analytics.marts TO DATABASE ROLE solenne_analytics.ar_marts_r;

GRANT CREATE TABLE, CREATE VIEW ON SCHEMA solenne_analytics.marts
    TO DATABASE ROLE solenne_analytics.ar_marts_rw;


-- #############################################################################
-- SOLENNE_APPS
-- #############################################################################

-- --- DASHBOARDS: Streamlit apps, deployed by SOLENNE_DASHBOARD_OWNER
-- (snow streamlit deploy); readers only need USAGE on the app.
CREATE OR ALTER DATABASE ROLE solenne_apps.ar_dashboards_r COMMENT = 'Open the Streamlit apps';
CREATE OR ALTER DATABASE ROLE solenne_apps.ar_dashboards_rw COMMENT = 'Deploy Streamlit apps';
GRANT DATABASE ROLE solenne_apps.ar_dashboards_r TO DATABASE ROLE solenne_apps.ar_dashboards_rw;

GRANT USAGE ON DATABASE solenne_apps TO DATABASE ROLE solenne_apps.ar_dashboards_r;
GRANT USAGE ON SCHEMA solenne_apps.dashboards TO DATABASE ROLE solenne_apps.ar_dashboards_r;
GRANT USAGE ON FUTURE STREAMLITS IN SCHEMA solenne_apps.dashboards TO DATABASE ROLE solenne_apps.ar_dashboards_r;

-- CREATE STAGE: the Snowflake CLI may upload the app files to a stage first.
GRANT CREATE STREAMLIT, CREATE STAGE ON SCHEMA solenne_apps.dashboards
    TO DATABASE ROLE solenne_apps.ar_dashboards_rw;

-- --- ML: models and their output tables -----------------------------------
CREATE OR ALTER DATABASE ROLE solenne_apps.ar_ml_r COMMENT = 'Read ML outputs';
CREATE OR ALTER DATABASE ROLE solenne_apps.ar_ml_rw COMMENT = 'Train ML models and write their outputs';
GRANT DATABASE ROLE solenne_apps.ar_ml_r TO DATABASE ROLE solenne_apps.ar_ml_rw;

GRANT USAGE ON DATABASE solenne_apps TO DATABASE ROLE solenne_apps.ar_ml_r;
GRANT USAGE ON SCHEMA solenne_apps.ml TO DATABASE ROLE solenne_apps.ar_ml_r;
GRANT SELECT ON ALL TABLES IN SCHEMA solenne_apps.ml TO DATABASE ROLE solenne_apps.ar_ml_r;
GRANT SELECT ON FUTURE TABLES IN SCHEMA solenne_apps.ml TO DATABASE ROLE solenne_apps.ar_ml_r;
GRANT SELECT ON ALL VIEWS IN SCHEMA solenne_apps.ml TO DATABASE ROLE solenne_apps.ar_ml_r;
GRANT SELECT ON FUTURE VIEWS IN SCHEMA solenne_apps.ml TO DATABASE ROLE solenne_apps.ar_ml_r;

GRANT CREATE TABLE, CREATE VIEW ON SCHEMA solenne_apps.ml TO DATABASE ROLE solenne_apps.ar_ml_rw;
GRANT CREATE SNOWFLAKE.ML.FORECAST ON SCHEMA solenne_apps.ml TO DATABASE ROLE solenne_apps.ar_ml_rw;
GRANT CREATE SNOWFLAKE.ML.ANOMALY_DETECTION ON SCHEMA solenne_apps.ml TO DATABASE ROLE solenne_apps.ar_ml_rw;


-- #############################################################################
-- SOLENNE_ADMIN
-- GOVERNANCE stays with the platform admin role. OPS holds the pipeline:
-- workload roles create and own their procedures and tasks there, so each
-- task runs with the smallest set of privileges. MONITORING follows the same
-- idea: SOLENNE_MONITOR creates and owns the alerts that run there.
-- #############################################################################

-- --- OPS: pipeline procedures, tasks, run logs and the dbt project ----------
-- _R reads the run logs (the transformer streams the loader's load log).
-- _RW deploys pipeline objects; each workload role owns what it creates.
CREATE OR ALTER DATABASE ROLE solenne_admin.ar_ops_r
    COMMENT = 'Read the pipeline run logs in SOLENNE_ADMIN.OPS';
CREATE OR ALTER DATABASE ROLE solenne_admin.ar_ops_rw
    COMMENT = 'Create procedures, tasks, run logs, streams and dbt projects in SOLENNE_ADMIN.OPS';
GRANT DATABASE ROLE solenne_admin.ar_ops_r TO DATABASE ROLE solenne_admin.ar_ops_rw;

GRANT USAGE ON DATABASE solenne_admin TO DATABASE ROLE solenne_admin.ar_ops_r;
GRANT USAGE ON SCHEMA solenne_admin.ops TO DATABASE ROLE solenne_admin.ar_ops_r;
GRANT SELECT ON ALL TABLES IN SCHEMA solenne_admin.ops TO DATABASE ROLE solenne_admin.ar_ops_r;
GRANT SELECT ON FUTURE TABLES IN SCHEMA solenne_admin.ops TO DATABASE ROLE solenne_admin.ar_ops_r;

GRANT CREATE PROCEDURE, CREATE TASK, CREATE TABLE, CREATE STREAM, CREATE DBT PROJECT
    ON SCHEMA solenne_admin.ops TO DATABASE ROLE solenne_admin.ar_ops_rw;
-- Procedure code (Python files) is uploaded to a stage in OPS (08_ingestion.sql).
GRANT READ ON ALL STAGES IN SCHEMA solenne_admin.ops TO DATABASE ROLE solenne_admin.ar_ops_rw;
GRANT READ ON FUTURE STAGES IN SCHEMA solenne_admin.ops TO DATABASE ROLE solenne_admin.ar_ops_rw;

-- --- MONITORING: alerts, alert log, cost and usage views --------------------
-- _R reads the alert log and the views. _RW creates them; the views read
-- SNOWFLAKE.ACCOUNT_USAGE with the privileges of their owner (SOLENNE_MONITOR,
-- 01_roles.sql), so a reader needs no access to the SNOWFLAKE database.
CREATE OR ALTER DATABASE ROLE solenne_admin.ar_monitoring_r
    COMMENT = 'Read the alert log and the cost and usage views in SOLENNE_ADMIN.MONITORING';
CREATE OR ALTER DATABASE ROLE solenne_admin.ar_monitoring_rw
    COMMENT = 'Create alerts, tables and views in SOLENNE_ADMIN.MONITORING';
GRANT DATABASE ROLE solenne_admin.ar_monitoring_r TO DATABASE ROLE solenne_admin.ar_monitoring_rw;

GRANT USAGE ON DATABASE solenne_admin TO DATABASE ROLE solenne_admin.ar_monitoring_r;
GRANT USAGE ON SCHEMA solenne_admin.monitoring TO DATABASE ROLE solenne_admin.ar_monitoring_r;
GRANT SELECT ON ALL TABLES IN SCHEMA solenne_admin.monitoring TO DATABASE ROLE solenne_admin.ar_monitoring_r;
GRANT SELECT ON FUTURE TABLES IN SCHEMA solenne_admin.monitoring TO DATABASE ROLE solenne_admin.ar_monitoring_r;
GRANT SELECT ON ALL VIEWS IN SCHEMA solenne_admin.monitoring TO DATABASE ROLE solenne_admin.ar_monitoring_r;
GRANT SELECT ON FUTURE VIEWS IN SCHEMA solenne_admin.monitoring TO DATABASE ROLE solenne_admin.ar_monitoring_r;

GRANT CREATE ALERT, CREATE TABLE, CREATE VIEW ON SCHEMA solenne_admin.monitoring
    TO DATABASE ROLE solenne_admin.ar_monitoring_rw;


-- #############################################################################
-- Functional roles <- access roles
-- #############################################################################

-- LOADER: append to RAW, read and write the landing stage, run the ingestion
-- procedures and tasks it owns in OPS.
GRANT DATABASE ROLE solenne_raw.ar_landing_rw TO ROLE solenne_loader;
GRANT DATABASE ROLE solenne_raw.ar_pos_rw TO ROLE solenne_loader;
GRANT DATABASE ROLE solenne_raw.ar_master_rw TO ROLE solenne_loader;
GRANT DATABASE ROLE solenne_raw.ar_feedback_rw TO ROLE solenne_loader;
GRANT DATABASE ROLE solenne_admin.ar_ops_rw TO ROLE solenne_loader;

-- TRANSFORMER: read RAW tables, build every ANALYTICS layer, own the dbt
-- project and its tasks in OPS.
GRANT DATABASE ROLE solenne_admin.ar_ops_rw TO ROLE solenne_transformer;
GRANT DATABASE ROLE solenne_raw.ar_pos_r TO ROLE solenne_transformer;
GRANT DATABASE ROLE solenne_raw.ar_master_r TO ROLE solenne_transformer;
GRANT DATABASE ROLE solenne_raw.ar_feedback_r TO ROLE solenne_transformer;
GRANT DATABASE ROLE solenne_analytics.ar_staging_rw TO ROLE solenne_transformer;
GRANT DATABASE ROLE solenne_analytics.ar_core_rw TO ROLE solenne_transformer;
GRANT DATABASE ROLE solenne_analytics.ar_marts_rw TO ROLE solenne_transformer;

-- ANALYST: core and marts (customer PII masked by policy, see 06).
GRANT DATABASE ROLE solenne_analytics.ar_core_r TO ROLE solenne_analyst;
GRANT DATABASE ROLE solenne_analytics.ar_marts_r TO ROLE solenne_analyst;
GRANT DATABASE ROLE solenne_apps.ar_dashboards_r TO ROLE solenne_analyst;

-- REGION_MANAGER: marts (row access policy limits them to their region) and
-- the dashboard.
GRANT DATABASE ROLE solenne_analytics.ar_marts_r TO ROLE solenne_region_manager;
GRANT DATABASE ROLE solenne_apps.ar_dashboards_r TO ROLE solenne_region_manager;

-- DATA_SCIENTIST: core and marts, the dashboard, and its own ML schema.
GRANT DATABASE ROLE solenne_analytics.ar_core_r TO ROLE solenne_data_scientist;
GRANT DATABASE ROLE solenne_analytics.ar_marts_r TO ROLE solenne_data_scientist;
GRANT DATABASE ROLE solenne_apps.ar_dashboards_r TO ROLE solenne_data_scientist;
GRANT DATABASE ROLE solenne_apps.ar_ml_rw TO ROLE solenne_data_scientist;

-- DASHBOARD_OWNER: deploys the Streamlit apps. No ANALYTICS access role: the
-- app reads the marts with the viewer's privileges (caller grants in
-- 12_dashboard.sql), so it can never show more than the viewer may see.
GRANT DATABASE ROLE solenne_apps.ar_dashboards_rw TO ROLE solenne_dashboard_owner;

-- MONITOR: owns what runs in MONITORING; reads the pipeline run logs in OPS
-- (an alert checks that today's RAW load happened). No access to the data
-- itself: the alerts watch the pipeline, not the sales.
GRANT DATABASE ROLE solenne_admin.ar_monitoring_rw TO ROLE solenne_monitor;
GRANT DATABASE ROLE solenne_admin.ar_ops_r TO ROLE solenne_monitor;
