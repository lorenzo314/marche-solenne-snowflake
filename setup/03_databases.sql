-- =============================================================================
-- 03_databases.sql
-- Databases and schemas, all owned by SOLENNE_PLATFORM_ADMIN.
--
-- Run as: SOLENNE_PLATFORM_ADMIN (granted to the installer in 01_roles.sql).
-- Idempotent: CREATE OR ALTER brings an existing database or schema back to
-- the definition below (comment, retention, managed access).
--
-- Every schema uses MANAGED ACCESS: whoever creates a table in it (dbt, the
-- loader) owns the table but cannot grant access to it. Only the schema owner
-- decides who reads what, through the future grants in 04_grants.sql.
-- =============================================================================

USE ROLE solenne_platform_admin;

-- -----------------------------------------------------------------------------
-- SOLENNE_RAW: data as received, append-only, never modified.
-- 7 days of Time Travel: RAW is the only copy of the source files' content.
-- -----------------------------------------------------------------------------
CREATE OR ALTER DATABASE solenne_raw
    DATA_RETENTION_TIME_IN_DAYS = 7
    COMMENT = 'Marché Solenne: raw data as received from the source systems. Append-only.';

CREATE OR ALTER SCHEMA solenne_raw.landing
    WITH MANAGED ACCESS
    COMMENT = 'Internal stage and file formats for incoming files';

CREATE OR ALTER SCHEMA solenne_raw.pos
    WITH MANAGED ACCESS
    COMMENT = 'Point of sale: tickets and ticket lines';

CREATE OR ALTER SCHEMA solenne_raw.master
    WITH MANAGED ACCESS
    COMMENT = 'Master data: stores, products, loyalty customers';

CREATE OR ALTER SCHEMA solenne_raw.feedback
    WITH MANAGED ACCESS
    COMMENT = 'Customer reviews (free text in French)';

-- -----------------------------------------------------------------------------
-- SOLENNE_ANALYTICS: built by dbt only. 1 day of Time Travel: everything here
-- can be rebuilt from RAW.
-- -----------------------------------------------------------------------------
CREATE OR ALTER DATABASE solenne_analytics
    DATA_RETENTION_TIME_IN_DAYS = 1
    COMMENT = 'Marché Solenne: models built by dbt from SOLENNE_RAW. Do not edit by hand.';

CREATE OR ALTER SCHEMA solenne_analytics.staging
    WITH MANAGED ACCESS
    COMMENT = 'dbt staging views: renamed, typed, deduplicated sources';

CREATE OR ALTER SCHEMA solenne_analytics.core
    WITH MANAGED ACCESS
    COMMENT = 'dbt core models: facts and dimensions';

CREATE OR ALTER SCHEMA solenne_analytics.marts
    WITH MANAGED ACCESS
    COMMENT = 'dbt marts: reporting tables for dashboards and analysts';

-- -----------------------------------------------------------------------------
-- SOLENNE_APPS: consumer applications and their outputs.
-- -----------------------------------------------------------------------------
CREATE OR ALTER DATABASE solenne_apps
    DATA_RETENTION_TIME_IN_DAYS = 1
    COMMENT = 'Marché Solenne: Streamlit apps, ML models and their outputs.';

CREATE OR ALTER SCHEMA solenne_apps.dashboards
    WITH MANAGED ACCESS
    COMMENT = 'Streamlit apps';

CREATE OR ALTER SCHEMA solenne_apps.ml
    WITH MANAGED ACCESS
    COMMENT = 'ML models (forecast, anomaly detection) and their outputs';

-- -----------------------------------------------------------------------------
-- SOLENNE_ADMIN: platform objects (policies, monitoring, orchestration).
-- -----------------------------------------------------------------------------
CREATE OR ALTER DATABASE solenne_admin
    DATA_RETENTION_TIME_IN_DAYS = 1
    COMMENT = 'Marché Solenne: platform objects. Governance, monitoring, operations.';

CREATE OR ALTER SCHEMA solenne_admin.governance
    WITH MANAGED ACCESS
    COMMENT = 'Masking and row access policies, tags, user-to-region mapping';

CREATE OR ALTER SCHEMA solenne_admin.monitoring
    WITH MANAGED ACCESS
    COMMENT = 'Alerts, alert log, cost and usage views';

CREATE OR ALTER SCHEMA solenne_admin.ops
    WITH MANAGED ACCESS
    COMMENT = 'Procedures and tasks: daily generate, load, dbt build';

-- Snowflake creates a PUBLIC schema in every new database. It is not part of
-- the design, so it goes: nothing can be created there by mistake.
DROP SCHEMA IF EXISTS solenne_raw.public;
DROP SCHEMA IF EXISTS solenne_analytics.public;
DROP SCHEMA IF EXISTS solenne_apps.public;
DROP SCHEMA IF EXISTS solenne_admin.public;
