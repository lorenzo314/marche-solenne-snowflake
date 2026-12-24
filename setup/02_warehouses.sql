-- =============================================================================
-- 02_warehouses.sql
-- One XSMALL warehouse per workload, all capped by one resource monitor.
--
-- Run as: ACCOUNTADMIN (switches to SOLENNE_PLATFORM_ADMIN to create the
-- warehouses, back to ACCOUNTADMIN for the resource monitor).
--
-- Idempotency: CREATE WAREHOUSE IF NOT EXISTS, then ALTER WAREHOUSE SET to
-- bring an existing warehouse back to the expected settings.
-- CREATE OR ALTER WAREHOUSE is not used on purpose: it unsets every property
-- missing from the statement, which would detach the resource monitor
-- (only ACCOUNTADMIN may set it) on every re-run.
-- =============================================================================

USE ROLE solenne_platform_admin;

CREATE WAREHOUSE IF NOT EXISTS solenne_load_wh
    WAREHOUSE_SIZE = XSMALL
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    INITIALLY_SUSPENDED = TRUE;

CREATE WAREHOUSE IF NOT EXISTS solenne_transform_wh
    WAREHOUSE_SIZE = XSMALL
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    INITIALLY_SUSPENDED = TRUE;

CREATE WAREHOUSE IF NOT EXISTS solenne_bi_wh
    WAREHOUSE_SIZE = XSMALL
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    INITIALLY_SUSPENDED = TRUE;

CREATE WAREHOUSE IF NOT EXISTS solenne_ds_wh
    WAREHOUSE_SIZE = XSMALL
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    INITIALLY_SUSPENDED = TRUE;

-- Converge existing warehouses to the expected settings.
-- STATEMENT_TIMEOUT_IN_SECONDS stops a runaway query from burning credits.
ALTER WAREHOUSE solenne_load_wh SET
    WAREHOUSE_SIZE = XSMALL
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    STATEMENT_TIMEOUT_IN_SECONDS = 1800
    COMMENT = 'Marché Solenne: file generation and COPY INTO the RAW tables';

ALTER WAREHOUSE solenne_transform_wh SET
    WAREHOUSE_SIZE = XSMALL
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    STATEMENT_TIMEOUT_IN_SECONDS = 1800
    COMMENT = 'Marché Solenne: dbt builds';

ALTER WAREHOUSE solenne_bi_wh SET
    WAREHOUSE_SIZE = XSMALL
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    STATEMENT_TIMEOUT_IN_SECONDS = 600
    COMMENT = 'Marché Solenne: dashboards and analyst queries';

ALTER WAREHOUSE solenne_ds_wh SET
    WAREHOUSE_SIZE = XSMALL
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    STATEMENT_TIMEOUT_IN_SECONDS = 1800
    COMMENT = 'Marché Solenne: data science and ML functions';

-- Who may use which warehouse. The platform admin owns all four and
-- inherits every functional role, so it needs no grant here.
GRANT USAGE, OPERATE ON WAREHOUSE solenne_load_wh TO ROLE solenne_loader;
GRANT USAGE, OPERATE ON WAREHOUSE solenne_transform_wh TO ROLE solenne_transformer;
GRANT USAGE ON WAREHOUSE solenne_bi_wh TO ROLE solenne_analyst;
GRANT USAGE ON WAREHOUSE solenne_bi_wh TO ROLE solenne_region_manager;
GRANT USAGE, OPERATE ON WAREHOUSE solenne_ds_wh TO ROLE solenne_data_scientist;
-- The dashboard's warehouse. The owner needs USAGE to create and start the
-- app; the app's queries run as the viewer, who also needs USAGE (analysts
-- and regional managers above, data scientists here).
GRANT USAGE ON WAREHOUSE solenne_bi_wh TO ROLE solenne_dashboard_owner;
GRANT USAGE ON WAREHOUSE solenne_bi_wh TO ROLE solenne_data_scientist;

-- -----------------------------------------------------------------------------
-- Resource monitor: a monthly cap for the four warehouses.
-- Expected use is about 3 credits a month (a few minutes of XSMALL per day for
-- generate + load + dbt, plus dashboards); 20 leaves room for the initial
-- history load and exploration. Raise it with:
--   ALTER RESOURCE MONITOR solenne_monthly_rm SET CREDIT_QUOTA = 40;
-- Not covered by a resource monitor: Cortex AI functions, serverless tasks,
-- Snowpark Container Services. The views of 13_monitoring.sql show their cost.
-- -----------------------------------------------------------------------------
USE ROLE accountadmin;

-- IF NOT EXISTS + ALTER: a re-run keeps the credits already counted this month.
CREATE RESOURCE MONITOR IF NOT EXISTS solenne_monthly_rm
    WITH CREDIT_QUOTA = 20
    FREQUENCY = MONTHLY
    START_TIMESTAMP = IMMEDIATELY;

ALTER RESOURCE MONITOR solenne_monthly_rm SET
    CREDIT_QUOTA = 20
    TRIGGERS
        ON 50 PERCENT DO NOTIFY
        ON 80 PERCENT DO NOTIFY
        ON 100 PERCENT DO SUSPEND
        ON 110 PERCENT DO SUSPEND_IMMEDIATE;

ALTER WAREHOUSE solenne_load_wh SET RESOURCE_MONITOR = solenne_monthly_rm;
ALTER WAREHOUSE solenne_transform_wh SET RESOURCE_MONITOR = solenne_monthly_rm;
ALTER WAREHOUSE solenne_bi_wh SET RESOURCE_MONITOR = solenne_monthly_rm;
ALTER WAREHOUSE solenne_ds_wh SET RESOURCE_MONITOR = solenne_monthly_rm;

-- The platform team can see quota and usage (SHOW RESOURCE MONITORS).
GRANT MONITOR ON RESOURCE MONITOR solenne_monthly_rm TO ROLE solenne_platform_admin;
