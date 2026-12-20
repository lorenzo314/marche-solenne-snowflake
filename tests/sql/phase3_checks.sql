-- =============================================================================
-- tests/sql/phase3_checks.sql
-- Checks the dbt layer: the project object, the models, row counts against
-- RAW, the governance attached by dbt (PII tags, region row access policy),
-- what each role actually sees, incremental runs, and the dbt task graph.
--
-- Run as: the installer (ACCOUNTADMIN), after scripts/install.sh and after
-- the dbt task graph has run once (it runs after every RAW load: the daily
-- load at 06:00, or phase2_checks.sql, which loads twice):
--   snow sql -c <connection> -f tests/sql/phase3_checks.sql
-- Changes:
--   - maps the installer's own user to one region in
--     GOVERNANCE.USER_REGION_MAP for check D11, and removes the mapping at
--     the end (and at the start, in case an earlier run stopped half way);
--   - runs the incremental models once (EXECUTE DBT PROJECT), after which no
--     loaded row may be left for the next run (D13). Under a minute.
-- Everything else is SELECT.
--
-- Output: the LAST result is a table with one line per check and a
-- PASS/FAIL column.
-- =============================================================================

USE ROLE solenne_platform_admin;
USE WAREHOUSE solenne_transform_wh;
USE SECONDARY ROLES NONE;

SET installer = CURRENT_USER();
DELETE FROM solenne_admin.governance.user_region_map
WHERE user_name = $installer;

-- --- dbt project object ------------------------------------------------------------
SHOW DBT PROJECTS IN SCHEMA solenne_admin.ops;
SET qid = LAST_QUERY_ID();
SET d01 = (
    SELECT LISTAGG("name" || ':' || "owner" || ':' || "dbt_version", ',')
    FROM TABLE(RESULT_SCAN($qid))
);

-- --- Models per schema (tables include the two seeds in STAGING) ------------------
SET d02 = (
    SELECT LISTAGG(table_schema || ' ' || table_type || ' ' || n, ', ')
        WITHIN GROUP (ORDER BY table_schema, table_type)
    FROM (
        SELECT
            table_schema,
            table_type,
            COUNT(*) AS n
        FROM solenne_analytics.information_schema.tables
        WHERE table_schema IN ('STAGING', 'CORE', 'MARTS')
        GROUP BY table_schema, table_type
    )
);

-- --- Row counts: CORE holds every RAW row exactly once ------------------------------
SET d03 = (
    SELECT (SELECT COUNT(*) FROM solenne_analytics.core.fct_tickets)
        - (SELECT COUNT(DISTINCT ticket_id) FROM solenne_raw.pos.tickets)
);
SET d04 = (
    SELECT (SELECT COUNT(*) FROM solenne_analytics.core.fct_ticket_lines)
        - (SELECT COUNT(*) FROM solenne_raw.pos.ticket_lines)
);
SET d05 = (
    SELECT (SELECT COUNT(*) FROM solenne_analytics.core.dim_customers)
        - (SELECT COUNT(DISTINCT customer_id) FROM solenne_raw.master.customers)
);

-- --- Governance attached by dbt -------------------------------------------------------
SET d06 = (
    SELECT LISTAGG(column_name || '=' || tag_value, ',') WITHIN GROUP (ORDER BY column_name)
    FROM TABLE(
        solenne_analytics.information_schema.tag_references_all_columns(
            'solenne_analytics.core.dim_customers', 'table'
        )
    )
    WHERE tag_name = 'PII'
);

SET d07 = (
    SELECT LISTAGG(ref_entity_name, ',') WITHIN GROUP (ORDER BY ref_entity_name)
    FROM TABLE(
        solenne_admin.information_schema.policy_references(
            policy_name => 'solenne_admin.governance.region_rap'
        )
    )
);

-- --- Business patterns in the marts -------------------------------------------------
SET d08 = (
    SELECT COUNT(*)
    FROM solenne_analytics.marts.daily_store_sales
    WHERE store_id = 19
        AND date_day BETWEEN '2025-06-02' AND '2025-06-22'
        AND ticket_count = 0
);

-- --- What each role sees -------------------------------------------------------------
-- ANALYST: personal data generalised (birth date -> 1 January, coordinates
-- rounded to 0.1 degree), every region.
USE ROLE solenne_analyst;
USE WAREHOUSE solenne_bi_wh;
USE SECONDARY ROLES NONE;

SET d09 = (
    SELECT COUNT_IF(birth_date != DATE_TRUNC('year', birth_date))
        + COUNT_IF(home_latitude != ROUND(home_latitude, 1))
    FROM solenne_analytics.core.dim_customers
);
SET d10 = (SELECT COUNT(DISTINCT region) FROM solenne_analytics.marts.daily_store_sales);

-- DATA_SCIENTIST: exact personal data.
USE ROLE solenne_data_scientist;
USE WAREHOUSE solenne_ds_wh;
USE SECONDARY ROLES NONE;

SET d12 = (
    SELECT IFF(COUNT_IF(birth_date != DATE_TRUNC('year', birth_date)) > 0, 'true', 'false')
    FROM solenne_analytics.core.dim_customers
);

-- REGION_MANAGER: the policy filters on CURRENT_USER(), so the installer is
-- mapped to one region for the time of the check.
USE ROLE solenne_platform_admin;
INSERT INTO solenne_admin.governance.user_region_map (user_name, region)
    VALUES ($installer, 'Auvergne-Rhône-Alpes');

USE ROLE solenne_region_manager;
USE WAREHOUSE solenne_bi_wh;
USE SECONDARY ROLES NONE;

SET d11 = (
    SELECT LISTAGG(DISTINCT region, ',')
    FROM solenne_analytics.marts.customer_rfm
);

USE ROLE solenne_platform_admin;
DELETE FROM solenne_admin.governance.user_region_map
WHERE user_name = $installer;

-- --- Incremental: after a run, nothing is left for the next one ---------------------
-- Each incremental model takes the staging rows loaded after its own latest
-- loaded_at. Right after a run that set must be empty: the next run will
-- only process what the next load brings. (Row counts in the query history
-- are not used: ROWS_PRODUCED of a MERGE that changes nothing is not 0.)
USE ROLE solenne_transformer;
USE WAREHOUSE solenne_transform_wh;
USE SECONDARY ROLES NONE;

EXECUTE DBT PROJECT solenne_admin.ops.solenne_dbt
ARGS = 'run --select config.materialized:incremental --target prod';

SET d13_customers = (
    SELECT COUNT(*)
    FROM solenne_analytics.staging.stg_master__customers AS s
    WHERE s.loaded_at > (SELECT MAX(c.loaded_at) FROM solenne_analytics.core.dim_customers AS c)
);
SET d13_tickets = (
    SELECT COUNT(*)
    FROM solenne_analytics.staging.stg_pos__tickets AS s
    WHERE s.loaded_at > (SELECT MAX(c.loaded_at) FROM solenne_analytics.core.fct_tickets AS c)
);
SET d13_lines = (
    SELECT COUNT(*)
    FROM solenne_analytics.staging.stg_pos__ticket_lines AS s
    WHERE s.loaded_at > (SELECT MAX(c.loaded_at) FROM solenne_analytics.core.fct_ticket_lines AS c)
);
SET d13_reviews = (
    SELECT COUNT(*)
    FROM solenne_analytics.staging.stg_feedback__reviews AS s
    WHERE s.loaded_at > (SELECT MAX(c.loaded_at) FROM solenne_analytics.core.fct_reviews AS c)
);

-- The dbt task graph and its stream, as their owner sees them.
SHOW TASKS IN SCHEMA solenne_admin.ops;
SET qid = LAST_QUERY_ID();
SET d14 = (
    SELECT LISTAGG("name" || ':' || "state", ',') WITHIN GROUP (ORDER BY "name")
    FROM TABLE(RESULT_SCAN($qid))
);

SHOW STREAMS IN SCHEMA solenne_admin.ops;
SET qid = LAST_QUERY_ID();
SET d15 = (
    SELECT LISTAGG("name" || ':' || "mode" || ':stale=' || "stale", ',')
    FROM TABLE(RESULT_SCAN($qid))
);

-- Last completed run of each task of the graph. SKIPPED is left out: the
-- trigger is evaluated again after every run and skips while the stream is
-- empty, which is its normal state between loads.
SET d16 = (
    SELECT LISTAGG(name || ':' || state, ',') WITHIN GROUP (ORDER BY name)
    FROM (
        SELECT
            name,
            state
        FROM TABLE(solenne_admin.information_schema.task_history(result_limit => 1000))
        WHERE database_name = 'SOLENNE_ADMIN'
            AND STARTSWITH(name, 'DBT_')
            AND state NOT IN ('SCHEDULED', 'EXECUTING', 'SKIPPED')
        QUALIFY ROW_NUMBER() OVER (PARTITION BY name ORDER BY scheduled_time DESC) = 1
    )
);

SET d17 = (
    SELECT IFF(COUNT(*) > 0 AND MIN(load_count) >= 1, 'true', 'false')
    FROM solenne_admin.ops.dbt_trigger_log
);

-- --- Result ----------------------------------------------------------------------------
USE SECONDARY ROLES ALL;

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
        ('D01 dbt project: owner, dbt version', 'SOLENNE_DBT:SOLENNE_TRANSFORMER:1.11.11', $d01),
        (
            'D02 models per schema',
            'CORE BASE TABLE 7, MARTS BASE TABLE 4, STAGING BASE TABLE 2, STAGING VIEW 6',
            $d02
        ),
        ('D03 fct_tickets minus RAW tickets', '0', $d03::VARCHAR),
        ('D04 fct_ticket_lines minus RAW lines', '0', $d04::VARCHAR),
        ('D05 dim_customers minus RAW customers', '0', $d05::VARCHAR),
        (
            'D06 PII tags on dim_customers',
            'BIRTH_DATE=birth_date,HOME_LATITUDE=home_location,HOME_LONGITUDE=home_location',
            $d06
        ),
        (
            'D07 marts with REGION_RAP',
            'CUSTOMER_RFM,DAILY_STORE_SALES,MONTHLY_CATEGORY_SALES,MONTHLY_STORE_REVIEWS',
            $d07
        ),
        ('D08 Toulon days without sales, June 2025', '21', $d08::VARCHAR),
        ('D09 ANALYST: exact personal values seen', '0', $d09::VARCHAR),
        ('D10 ANALYST: regions seen', '12', $d10::VARCHAR),
        ('D11 REGION_MANAGER mapped to one region sees', 'Auvergne-Rhône-Alpes', COALESCE($d11, '')),
        ('D12 DATA_SCIENTIST: exact birth dates', 'true', $d12),
        (
            'D13 after a run, rows left for the next (customers, tickets, lines, reviews)', '0,0,0,0',
            $d13_customers || ',' || $d13_tickets || ',' || $d13_lines || ',' || $d13_reviews
        ),
        (
            'D14 dbt tasks',
            'DBT_BUILD:started,DBT_SOURCE_FRESHNESS:started,DBT_TRIGGER:started',
            COALESCE($d14, '')
        ),
        ('D15 stream on the load log', 'RAW_LOAD_LOG_STREAM:APPEND_ONLY:stale=false', COALESCE($d15, '')),
        (
            'D16 last run of each dbt task',
            'DBT_BUILD:SUCCEEDED,DBT_SOURCE_FRESHNESS:SUCCEEDED,DBT_TRIGGER:SUCCEEDED',
            COALESCE($d16, '')
        ),
        ('D17 trigger log: every run consumed a load', 'true', $d17)
)
ORDER BY check_name;
