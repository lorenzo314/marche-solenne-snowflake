-- =============================================================================
-- 12_dashboard.sql
-- What the Streamlit dashboard needs before it is deployed: a compute pool,
-- access to PyPI, and the caller grants that let the app query the marts
-- with the VIEWER's privileges.
--
-- Run as: ACCOUNTADMIN (switches to SOLENNE_PLATFORM_ADMIN for the objects it
-- owns). Idempotent: IF NOT EXISTS + ALTER for the pool and the integration,
-- GRANT is a no-op when the grant exists.
--
-- Why "restricted caller's rights":
--   A Streamlit app normally runs with its OWNER's rights. CURRENT_USER() and
--   IS_ROLE_IN_SESSION() inside REGION_RAP would then describe the owner, not
--   the person looking at the app: every viewer would see the same rows.
--   On a container runtime, an app can open a second connection,
--   st.connection("snowflake-callers-rights"), whose queries run as the
--   viewer (with the viewer's default role). REGION_RAP and the PII masking
--   then apply exactly as they do in a worksheet, and the app filters nothing
--   itself.
--   "Restricted": the app may only use those of the viewer's privileges that
--   a caller grant lists below (USAGE on the marts database and schema,
--   SELECT on the mart tables, USAGE on the BI warehouse). The owner role has
--   no SELECT of its own: the owner connection cannot read any data.
--
-- Cost: the app runs on one CPU_X64_XS node of SOLENNE_DASHBOARD_POOL while
-- it is in use, and stops after three days without a viewer; the pool then
-- suspends after 5 minutes. Compute pool credits are NOT covered by the
-- resource monitor in 02_warehouses.sql. To stop it at once:
--   ALTER COMPUTE POOL solenne_dashboard_pool STOP ALL;
-- =============================================================================

USE ROLE solenne_platform_admin;

-- -----------------------------------------------------------------------------
-- Compute pool: runs the app's Python code (its queries run on SOLENNE_BI_WH).
-- One node of the smallest size: one Streamlit app per node.
-- -----------------------------------------------------------------------------
CREATE COMPUTE POOL IF NOT EXISTS solenne_dashboard_pool
    MIN_NODES = 1
    MAX_NODES = 1
    INSTANCE_FAMILY = CPU_X64_XS  -- noqa: CP02
    AUTO_SUSPEND_SECS = 300
    AUTO_RESUME = TRUE
    INITIALLY_SUSPENDED = TRUE
    COMMENT = 'Marché Solenne: runs the Streamlit dashboard (container runtime)';

ALTER COMPUTE POOL solenne_dashboard_pool SET
    MIN_NODES = 1
    MAX_NODES = 1
    AUTO_SUSPEND_SECS = 300
    AUTO_RESUME = TRUE
    COMMENT = 'Marché Solenne: runs the Streamlit dashboard (container runtime)';

GRANT USAGE, MONITOR ON COMPUTE POOL solenne_dashboard_pool TO ROLE solenne_dashboard_owner;

-- -----------------------------------------------------------------------------
-- PyPI: a container runtime installs the app's Python packages (pyproject.toml)
-- with uv, and has no network access by default. The integration uses the
-- network rule Snowflake maintains for PyPI. Integrations are account objects,
-- created by ACCOUNTADMIN; 99_teardown.sql drops it.
-- -----------------------------------------------------------------------------
USE ROLE accountadmin;

CREATE EXTERNAL ACCESS INTEGRATION IF NOT EXISTS solenne_pypi_eai
    ALLOWED_NETWORK_RULES = (snowflake.external_access.pypi_rule)
    ENABLED = TRUE
    COMMENT = 'Marché Solenne: install Python packages from PyPI in the Streamlit dashboard';

ALTER EXTERNAL ACCESS INTEGRATION solenne_pypi_eai SET
    ALLOWED_NETWORK_RULES = (snowflake.external_access.pypi_rule)
    ENABLED = TRUE;

GRANT USAGE ON INTEGRATION solenne_pypi_eai TO ROLE solenne_dashboard_owner;

-- -----------------------------------------------------------------------------
-- Caller grants: which of the viewer's privileges the dashboard may use.
-- They grant nothing to the owner role itself. A viewer still needs the
-- privilege (functional role -> AR_MARTS_R), and REGION_RAP still filters.
-- INHERITED ... ON ALL TABLES also covers marts that dbt creates later.
-- -----------------------------------------------------------------------------
USE ROLE solenne_platform_admin;

GRANT CALLER USAGE ON DATABASE solenne_analytics TO ROLE solenne_dashboard_owner;
GRANT CALLER USAGE ON SCHEMA solenne_analytics.marts TO ROLE solenne_dashboard_owner;
GRANT INHERITED CALLER SELECT ON ALL TABLES IN SCHEMA solenne_analytics.marts
    TO ROLE solenne_dashboard_owner;
GRANT CALLER USAGE ON WAREHOUSE solenne_bi_wh TO ROLE solenne_dashboard_owner;
