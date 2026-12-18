-- =============================================================================
-- 08_ingestion.sql
-- The two procedures of the daily ingestion:
--   GENERATE_SOURCE_FILES  plays the source systems: writes the missing days
--                          of CSV files into @SOLENNE_RAW.LANDING.INBOUND
--   LOAD_RAW_FILES         COPY INTO the RAW tables (load history: a file is
--                          never loaded twice), then adds one row to
--                          RAW_LOAD_LOG
--
-- RAW_LOAD_LOG is the hand-off to dbt: a stream on it starts the dbt build
-- once every RAW table of a run is loaded (phase 3). It also records what
-- each run added, for monitoring.
--
-- Run as: ACCOUNTADMIN, through scripts/install.sh, which sets
--   <% repo_root %>   absolute path of the repository (for the PUT below)
-- Idempotent: the code file is overwritten, the procedures are replaced.
--
-- Ownership: the platform admin owns the code stage; SOLENNE_LOADER creates
-- and owns both procedures. They run with owner's rights, so a task owned by
-- the loader can call them and nothing else gets write access to RAW.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Code stage: Python files imported by procedures
-- -----------------------------------------------------------------------------
USE ROLE solenne_platform_admin;

CREATE OR ALTER STAGE solenne_admin.ops.code
    DIRECTORY = (ENABLE = TRUE)
    ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')
    COMMENT = 'Python code of the procedures, uploaded by scripts/install.sh';

-- AUTO_COMPRESS = FALSE: procedures import the .py file as is.
PUT 'file://<% repo_root %>/generator/solenne_generator.py' @solenne_admin.ops.code/generator/
    AUTO_COMPRESS = FALSE
    OVERWRITE = TRUE;


-- -----------------------------------------------------------------------------
-- Load log and procedures, owned by the loader
-- -----------------------------------------------------------------------------
USE ROLE solenne_loader;
USE WAREHOUSE solenne_load_wh;

-- One row per successful run of LOAD_RAW_FILES, written after the last COPY.
-- Change tracking lets the transformer put a stream on it. IF NOT EXISTS +
-- ALTER, as for warehouses: the log keeps its rows when the file is re-run.
CREATE TABLE IF NOT EXISTS solenne_admin.ops.raw_load_log (
    run_started_at TIMESTAMP_LTZ NOT NULL COMMENT 'Start of the LOAD_RAW_FILES call',
    run_finished_at TIMESTAMP_LTZ NOT NULL COMMENT 'End of the last COPY',
    rows_loaded VARIANT COMMENT 'Rows added to each RAW table, e.g. {"solenne_raw.pos.tickets": 812}',
    total_rows NUMBER NOT NULL COMMENT 'Rows added to all RAW tables; 0 when no new file arrived'
)
CHANGE_TRACKING = TRUE
COMMENT = 'One row per successful RAW load. A stream on it triggers the dbt build.';

ALTER TABLE solenne_admin.ops.raw_load_log SET
    CHANGE_TRACKING = TRUE
    COMMENT = 'One row per successful RAW load. A stream on it triggers the dbt build.';

-- Standard library only: no third-party package to approve or install.
-- Without an argument it produces every missing day up to yesterday
-- (Europe/Paris); a date argument stops earlier, for tests.
CREATE OR REPLACE PROCEDURE solenne_admin.ops.generate_source_files(end_date DATE DEFAULT NULL)
    RETURNS VARIANT
    LANGUAGE PYTHON
    RUNTIME_VERSION = '3.11'
    PACKAGES = ('snowflake-snowpark-python')
    IMPORTS = ('@solenne_admin.ops.code/generator/solenne_generator.py')
    HANDLER = 'solenne_generator.run'
    -- EXECUTE AS must be the last option, after COMMENT.
    COMMENT = 'Simulated source systems: writes the missing days of source files to the landing stage'
    EXECUTE AS OWNER;

-- One COPY per source folder. Files are matched to table columns by header
-- name, and three load-metadata columns are filled by COPY itself.
-- Then one row in RAW_LOAD_LOG, also when nothing new arrived: the log shows
-- that the load ran. A failed COPY aborts the call, so no row is written.
-- Returns the number of rows added to each table.
CREATE OR REPLACE PROCEDURE solenne_admin.ops.load_raw_files()
    RETURNS VARIANT
    LANGUAGE SQL
    COMMENT = 'COPY INTO the RAW tables every new file of the landing stage, then log the run'
    -- EXECUTE AS must be the last option, after COMMENT.
    EXECUTE AS OWNER
AS
$$
DECLARE
    sources CURSOR FOR
        SELECT column1 AS target_table, column2 AS stage_folder
        FROM VALUES
            ('solenne_raw.master.stores', 'master/stores/'),
            ('solenne_raw.master.products', 'master/products/'),
            ('solenne_raw.master.customers', 'master/customers/'),
            ('solenne_raw.pos.tickets', 'pos/tickets/'),
            ('solenne_raw.pos.ticket_lines', 'pos/ticket_lines/'),
            ('solenne_raw.feedback.reviews', 'feedback/reviews/');
    run_started_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP();
    rows_before NUMBER;
    rows_after NUMBER;
    total_rows NUMBER DEFAULT 0;
    summary OBJECT DEFAULT OBJECT_CONSTRUCT();
BEGIN
    FOR source IN sources DO
        LET target_table VARCHAR := source.target_table;
        LET stage_folder VARCHAR := source.stage_folder;
        SELECT COUNT(*) INTO :rows_before FROM IDENTIFIER(:target_table);
        EXECUTE IMMEDIATE
            'COPY INTO ' || target_table
            || ' FROM @solenne_raw.landing.inbound/' || stage_folder
            || ' FILE_FORMAT = (FORMAT_NAME = ''solenne_raw.landing.csv_with_header'')'
            || ' MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE'
            || ' INCLUDE_METADATA = (_source_file = METADATA$FILENAME,'
            || ' _source_row = METADATA$FILE_ROW_NUMBER, _loaded_at = METADATA$START_SCAN_TIME)'
            || ' ON_ERROR = ABORT_STATEMENT';
        SELECT COUNT(*) INTO :rows_after FROM IDENTIFIER(:target_table);
        summary := OBJECT_INSERT(summary, target_table, rows_after - rows_before);
        total_rows := total_rows + rows_after - rows_before;
    END FOR;
    -- The OBJECT goes through JSON text: a bind variable is a scalar.
    LET summary_json VARCHAR := TO_JSON(summary);
    INSERT INTO solenne_admin.ops.raw_load_log (run_started_at, run_finished_at, rows_loaded, total_rows)
        SELECT :run_started_at, CURRENT_TIMESTAMP(), PARSE_JSON(:summary_json), :total_rows;
    RETURN summary;
END;
$$;
