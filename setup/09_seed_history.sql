-- =============================================================================
-- 09_seed_history.sql
-- Initial history: every day from 1 January 2024 to yesterday.
--
-- Run as: ACCOUNTADMIN (switches to SOLENNE_LOADER).
-- Duration: a few minutes the first time (about 850 000 tickets); seconds on
-- later runs, which only produce the days that are still missing.
--
-- It is the same catch-up as the daily task: complete past months are written
-- as one file per source and month, the current month as daily files. Each
-- day has files under one name only, so nothing can be loaded twice.
-- =============================================================================

-- On a re-install, pause the dbt task graph: the load below would otherwise
-- start a dbt build while scripts/install.sh deploys and builds dbt itself.
-- 11_dbt_tasks.sql resumes it. (No-op on a first install: no task yet.)
USE ROLE solenne_transformer;
ALTER TASK IF EXISTS solenne_admin.ops.dbt_trigger SUSPEND;

USE ROLE solenne_loader;
USE WAREHOUSE solenne_load_wh;
USE SECONDARY ROLES NONE;

CALL solenne_admin.ops.generate_source_files();
CALL solenne_admin.ops.load_raw_files();

-- What is in RAW now (stores and products: one snapshot per file).
SELECT
    'tickets' AS raw_table,
    COUNT(*) AS row_count,
    MIN(ticket_date) AS first_day,
    MAX(ticket_date) AS last_day
FROM solenne_raw.pos.tickets
UNION ALL
SELECT
    'ticket_lines' AS raw_table,
    COUNT(*) AS row_count,
    NULL AS first_day,
    NULL AS last_day
FROM solenne_raw.pos.ticket_lines
UNION ALL
SELECT
    'stores' AS raw_table,
    COUNT(*) AS row_count,
    NULL AS first_day,
    NULL AS last_day
FROM solenne_raw.master.stores
UNION ALL
SELECT
    'products' AS raw_table,
    COUNT(*) AS row_count,
    NULL AS first_day,
    NULL AS last_day
FROM solenne_raw.master.products
UNION ALL
SELECT
    'customers' AS raw_table,
    COUNT(*) AS row_count,
    MIN(signup_date) AS first_day,
    MAX(signup_date) AS last_day
FROM solenne_raw.master.customers
UNION ALL
SELECT
    'reviews' AS raw_table,
    COUNT(*) AS row_count,
    MIN(review_date) AS first_day,
    MAX(review_date) AS last_day
FROM solenne_raw.feedback.reviews;
