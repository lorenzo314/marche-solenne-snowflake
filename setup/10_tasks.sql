-- =============================================================================
-- 10_tasks.sql
-- Daily ingestion, as a task graph owned by SOLENNE_LOADER:
--
--   DAILY_GENERATE_FILES   06:00 Europe/Paris: files for yesterday (and any
--        │                 missed day, if the account was idle)
--        └─ DAILY_LOAD_RAW COPY INTO the RAW tables
--
-- Run as: ACCOUNTADMIN (switches to SOLENNE_LOADER).
-- Idempotent: the root task is suspended, both tasks are brought to the
-- definition below with CREATE OR ALTER, then the graph is resumed.
--
-- Running the graph twice for the same day changes nothing: the generator
-- finds the day's files already in the stage, and COPY skips files it has
-- already loaded.
--
-- Return values: each task passes its procedure's result to
-- SYSTEM$SET_RETURN_VALUE, so RETURN_VALUE in TASK_HISTORY (and in
-- SOLENNE_ADMIN.MONITORING.TASK_RUNS) shows what the run did, as JSON:
-- the days generated, the rows added to each RAW table. Without that call
-- RETURN_VALUE stays empty, whatever the procedure returns. The body is a
-- Snowflake Scripting block inside EXECUTE IMMEDIATE $$ ... $$, so that the
-- Snowflake CLI does not split it at its semicolons.
--
-- Cost: about one minute of XSMALL a day. To stop it:
--   ALTER TASK solenne_admin.ops.daily_generate_files SUSPEND;
-- =============================================================================

USE ROLE solenne_loader;
USE WAREHOUSE solenne_load_wh;

-- A task graph can only be changed while its root task is suspended.
ALTER TASK IF EXISTS solenne_admin.ops.daily_generate_files SUSPEND;

CREATE OR ALTER TASK solenne_admin.ops.daily_generate_files
    WAREHOUSE = solenne_load_wh
    SCHEDULE = 'USING CRON 0 6 * * * Europe/Paris'
    TIMEZONE = 'Europe/Paris'
    USER_TASK_TIMEOUT_MS = 1800000
    COMMENT = 'Daily 06:00 Paris: simulated source systems write the missing days of files'
AS
    EXECUTE IMMEDIATE $$
    DECLARE
        result VARIANT;
    BEGIN
        CALL solenne_admin.ops.generate_source_files() INTO :result;
        -- A return value is limited to 10 kB.
        LET return_value VARCHAR := LEFT(TO_JSON(result), 10000);
        CALL SYSTEM$SET_RETURN_VALUE(:return_value);
        RETURN result;
    END;
    $$;

CREATE OR ALTER TASK solenne_admin.ops.daily_load_raw
    WAREHOUSE = solenne_load_wh
    TIMEZONE = 'Europe/Paris'
    USER_TASK_TIMEOUT_MS = 1800000
    COMMENT = 'After file generation: COPY INTO the RAW tables'
    AFTER solenne_admin.ops.daily_generate_files
AS
    EXECUTE IMMEDIATE $$
    DECLARE
        result VARIANT;
    BEGIN
        CALL solenne_admin.ops.load_raw_files() INTO :result;
        LET return_value VARCHAR := LEFT(TO_JSON(result), 10000);
        CALL SYSTEM$SET_RETURN_VALUE(:return_value);
        RETURN result;
    END;
    $$;

-- Resume the child, then the root.
SELECT SYSTEM$TASK_DEPENDENTS_ENABLE('solenne_admin.ops.daily_generate_files');

SHOW TASKS IN SCHEMA solenne_admin.ops;
