-- =============================================================================
-- 11_dbt_tasks.sql
-- Runs dbt after every RAW load, as a task graph owned by SOLENNE_TRANSFORMER:
--
--   loader: LOAD_RAW_FILES ──► one row in OPS.RAW_LOAD_LOG
--                                  │ stream RAW_LOAD_LOG_STREAM
--   DBT_TRIGGER            runs when the stream has data; records the loads
--        │                 it consumes in DBT_TRIGGER_LOG
--        └─ DBT_BUILD      EXECUTE DBT PROJECT ... build
--             └─ DBT_SOURCE_FRESHNESS   EXECUTE DBT PROJECT ... source freshness
--
-- Why not one graph with the loader's tasks: every task of a graph has the
-- same owner, and the loader must not be able to write ANALYTICS (nor dbt
-- RAW). Why a stream on a log and not on the RAW tables: LOAD_RAW_FILES runs
-- one COPY per table, and the log row is written only after the last one.
--
-- DBT_TRIGGER sets a return value (SYSTEM$SET_RETURN_VALUE): the loads it
-- consumed, as JSON, in RETURN_VALUE of TASK_HISTORY and MONITORING.TASK_RUNS.
-- The two dbt tasks run EXECUTE DBT PROJECT and have none; their results show
-- on the project's page in Snowsight.
--
-- DBT_TRIGGER must consume the stream: Snowflake checks the stream again
-- after each run and runs the task again while it has data. Consuming it
-- first also means a failed dbt build is not retried in a loop; it waits for
-- the next load (or a manual EXECUTE TASK).
--
-- Run as: ACCOUNTADMIN, after the dbt project is deployed (scripts/install.sh).
-- Idempotent: the stream and the log are kept (IF NOT EXISTS: re-creating the
-- stream would lose its position), the tasks are brought to the definition
-- below with CREATE OR ALTER while the graph is suspended, then resumed.
-- Loads logged while the graph was suspended (re-install) stay in the stream:
-- the graph then runs once right after it is resumed, and finds little to do.
--
-- Cost: one dbt build a day, about a minute of XSMALL. To stop it:
--   ALTER TASK solenne_admin.ops.dbt_trigger SUSPEND;
-- =============================================================================

USE ROLE solenne_transformer;
USE WAREHOUSE solenne_transform_wh;

-- A task graph can only be changed while its root task is suspended.
ALTER TASK IF EXISTS solenne_admin.ops.dbt_trigger SUSPEND;

-- Append-only: the loader only inserts into its log.
CREATE STREAM IF NOT EXISTS solenne_admin.ops.raw_load_log_stream
    ON TABLE solenne_admin.ops.raw_load_log
    APPEND_ONLY = TRUE
    COMMENT = 'New rows of RAW_LOAD_LOG: each one starts the dbt task graph';

CREATE TABLE IF NOT EXISTS solenne_admin.ops.dbt_trigger_log (
    triggered_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP() COMMENT 'Start of the DBT_TRIGGER run',
    load_count NUMBER COMMENT 'RAW loads consumed from the stream (usually 1)',
    last_load_finished_at TIMESTAMP_LTZ COMMENT 'End of the latest load consumed',
    rows_loaded NUMBER COMMENT 'Rows those loads added to RAW'
)
COMMENT = 'One row per run of the dbt task graph, with the RAW loads it reacts to';

CREATE OR ALTER TASK solenne_admin.ops.dbt_trigger
    WAREHOUSE = solenne_transform_wh
    TIMEZONE = 'Europe/Paris'
    USER_TASK_TIMEOUT_MS = 600000
    COMMENT = 'Triggered by a new RAW load: consumes the stream, then the dbt build runs'
    WHEN SYSTEM$STREAM_HAS_DATA('solenne_admin.ops.raw_load_log_stream')
AS
    EXECUTE IMMEDIATE $$
    DECLARE
        return_value VARCHAR;
    BEGIN
        -- Consumes the stream (the INSERT commits).
        INSERT INTO solenne_admin.ops.dbt_trigger_log (load_count, last_load_finished_at, rows_loaded)
        SELECT
            COUNT(*) AS load_count,
            MAX(run_finished_at) AS last_load_finished_at,
            SUM(total_rows) AS rows_loaded
        FROM solenne_admin.ops.raw_load_log_stream;
        -- The row just written: the latest one.
        SELECT TO_JSON(OBJECT_CONSTRUCT(
            'loads', load_count,
            'rows_loaded', rows_loaded,
            'last_load_finished_at', last_load_finished_at
        ))
        INTO :return_value
        FROM solenne_admin.ops.dbt_trigger_log
        ORDER BY triggered_at DESC
        LIMIT 1;
        CALL SYSTEM$SET_RETURN_VALUE(:return_value);
        RETURN return_value;
    END;
    $$;

-- EXECUTE DBT PROJECT needs a user-managed warehouse (no serverless task).
-- dbt builds with the profile's role, SOLENNE_TRANSFORMER, the task owner.
CREATE OR ALTER TASK solenne_admin.ops.dbt_build
    WAREHOUSE = solenne_transform_wh
    TIMEZONE = 'Europe/Paris'
    USER_TASK_TIMEOUT_MS = 3600000
    COMMENT = 'dbt build: incremental CORE, rebuilt MARTS, every test'
    AFTER solenne_admin.ops.dbt_trigger
AS
    EXECUTE DBT PROJECT solenne_admin.ops.solenne_dbt ARGS = 'build --target prod';

-- After the build, so a stale source fails this task without blocking the
-- build. Freshness results show on the project's page in Snowsight.
CREATE OR ALTER TASK solenne_admin.ops.dbt_source_freshness
    WAREHOUSE = solenne_transform_wh
    TIMEZONE = 'Europe/Paris'
    USER_TASK_TIMEOUT_MS = 600000
    COMMENT = 'dbt source freshness on the RAW tables'
    AFTER solenne_admin.ops.dbt_build
AS
    EXECUTE DBT PROJECT solenne_admin.ops.solenne_dbt ARGS = 'source freshness --target prod';

-- Resume the children, then the root.
SELECT SYSTEM$TASK_DEPENDENTS_ENABLE('solenne_admin.ops.dbt_trigger');

SHOW TASKS IN SCHEMA solenne_admin.ops;
