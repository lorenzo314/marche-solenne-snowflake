-- =============================================================================
-- tests/sql/phase2_checks.sql
-- Checks the daily ingestion: RAW content, idempotency, task graph, and the
-- business patterns hidden in the data.
--
-- Run as: the installer (ACCOUNTADMIN), after scripts/install.sh:
--   snow sql -c <connection> -f tests/sql/phase2_checks.sql
-- Changes: runs the generate + load procedures twice. If a day is missing
-- they add it (exactly what the daily task would do); the second run must
-- add nothing. Each load adds a row to OPS.RAW_LOAD_LOG, which starts a dbt
-- build once the phase 3 tasks exist. Then only SELECT.
--
-- Session variables used in the final VALUES clause hold numbers, dates or
-- text: Snowflake refuses a BOOLEAN variable there, so yes/no checks return
-- 'true' or 'false'.
--
-- Output: the LAST result is a table with one line per check and a
-- PASS/FAIL column.
-- =============================================================================

USE ROLE solenne_loader;
USE WAREHOUSE solenne_load_wh;
USE SECONDARY ROLES NONE;

-- --- Idempotency: the second run of the pipeline adds nothing --------------------
CALL solenne_admin.ops.generate_source_files();
CALL solenne_admin.ops.load_raw_files();

SET rows_after_first_run = (
    SELECT (SELECT COUNT(*) FROM solenne_raw.pos.tickets)
        + (SELECT COUNT(*) FROM solenne_raw.pos.ticket_lines)
        + (SELECT COUNT(*) FROM solenne_raw.master.customers)
        + (SELECT COUNT(*) FROM solenne_raw.feedback.reviews)
);

CALL solenne_admin.ops.generate_source_files();
SET qid = LAST_QUERY_ID();
SET p01 = (SELECT $1:periods::NUMBER FROM TABLE(RESULT_SCAN($qid)));

CALL solenne_admin.ops.load_raw_files();
SET qid = LAST_QUERY_ID();
SET p02 = (SELECT SUM(f.value::NUMBER) FROM TABLE(RESULT_SCAN($qid)) AS r, LATERAL FLATTEN(input => r.$1) AS f);

SET p03 = (
    SELECT (SELECT COUNT(*) FROM solenne_raw.pos.tickets)
        + (SELECT COUNT(*) FROM solenne_raw.pos.ticket_lines)
        + (SELECT COUNT(*) FROM solenne_raw.master.customers)
        + (SELECT COUNT(*) FROM solenne_raw.feedback.reviews)
        - $rows_after_first_run
);

-- --- Completeness and consistency ------------------------------------------------
SET yesterday = (SELECT CONVERT_TIMEZONE('Europe/Paris', CURRENT_TIMESTAMP())::DATE - 1);

SET p04 = (SELECT MIN(ticket_date) || ' / ' || MAX(ticket_date) FROM solenne_raw.pos.tickets);
SET p05 = (
    SELECT DATEDIFF('day', '2024-01-01'::DATE, $yesterday) + 1 - COUNT(DISTINCT ticket_date)
    FROM solenne_raw.pos.tickets
);
SET p06 = (SELECT COUNT(*) - COUNT(DISTINCT ticket_id) FROM solenne_raw.pos.tickets);
SET p07 = (
    SELECT COUNT(*)
    FROM solenne_raw.pos.ticket_lines AS l
    WHERE NOT EXISTS (
        SELECT 1
        FROM solenne_raw.pos.tickets AS t
        WHERE t.ticket_id = l.ticket_id
    )
);
SET p08 = (
    WITH line_totals AS (
        SELECT
            ticket_id,
            SUM(line_amount) AS lines_total
        FROM solenne_raw.pos.ticket_lines
        GROUP BY ticket_id
    )

    SELECT COUNT(*)
    FROM solenne_raw.pos.tickets AS t
        INNER JOIN line_totals AS l ON t.ticket_id = l.ticket_id
    WHERE t.total_amount <> l.lines_total
);
SET p09 = (
    SELECT COUNT(*) FROM solenne_raw.pos.tickets
    WHERE _source_file IS NULL OR _source_row IS NULL OR _loaded_at IS NULL
);
SET p10 = (SELECT COUNT(DISTINCT store_id) FROM solenne_raw.master.stores);
SET p11 = (SELECT COUNT(DISTINCT product_id) FROM solenne_raw.master.products);
SET p12 = (SELECT COUNT(*) - COUNT(DISTINCT customer_id) FROM solenne_raw.master.customers);

-- --- Business patterns -------------------------------------------------------------
-- December has the most tickets per day.
SET p13 = (
    SELECT MONTH(ticket_date)
    FROM solenne_raw.pos.tickets
    GROUP BY MONTH(ticket_date)
    ORDER BY COUNT(*) / COUNT(DISTINCT ticket_date) DESC
    LIMIT 1
);
-- Saturday is the busiest day of the week.
SET p14 = (
    SELECT DAYNAME(ticket_date)
    FROM solenne_raw.pos.tickets
    GROUP BY DAYNAME(ticket_date)
    ORDER BY COUNT(*) / COUNT(DISTINCT ticket_date) DESC
    LIMIT 1
);
-- Sunday: mornings only.
SET p15 = (
    SELECT MAX(HOUR(ticket_ts))
    FROM solenne_raw.pos.tickets
    WHERE DAYNAME(ticket_date) = 'Sun'
);
-- Toulon (19) closed from 2 to 22 June 2025.
SET p16 = (
    SELECT COUNT(*)
    FROM solenne_raw.pos.tickets
    WHERE store_id = 19 AND ticket_date BETWEEN '2025-06-02' AND '2025-06-22'
);
-- Lyon Confluence (44) opens on 1 March 2025.
SET p17 = (
    SELECT MIN(ticket_date)
    FROM solenne_raw.pos.tickets
    WHERE store_id = 44
);
-- Toys sell in November and December.
SET p18 = (
    WITH products AS (
        SELECT DISTINCT
            product_id,
            subcategory
        FROM solenne_raw.master.products
    )

    SELECT MONTH(t.ticket_date)
    FROM solenne_raw.pos.ticket_lines AS l
        INNER JOIN solenne_raw.pos.tickets AS t ON l.ticket_id = t.ticket_id
        INNER JOIN products AS p ON l.product_id = p.product_id
    WHERE p.subcategory = 'Jouets'
    GROUP BY MONTH(t.ticket_date)
    ORDER BY SUM(l.quantity) / COUNT(DISTINCT t.ticket_date) DESC
    LIMIT 1
);
-- The private label is cheaper: within each sub-category, its average price
-- divided by the other brands' average (base prices are 30 % lower, brands
-- are drawn at random, so the observed median is around 0.65).
SET p19 = (
    WITH products AS (
        SELECT DISTINCT
            product_id,
            subcategory,
            is_private_label,
            unit_price
        FROM solenne_raw.master.products
    ),

    ratios AS (
        SELECT
            subcategory,
            AVG(IFF(is_private_label, unit_price, NULL)) / AVG(IFF(NOT is_private_label, unit_price, NULL)) AS ratio
        FROM products
        GROUP BY subcategory
    )

    SELECT IFF(MEDIAN(ratio) BETWEEN 0.55 AND 0.80, 'true', 'false') FROM ratios
);
-- About 2 % of customers have no home coordinates.
SET p20 = (
    SELECT ROUND(100 * COUNT_IF(home_latitude IS NULL) / COUNT(*))
    FROM solenne_raw.master.customers
);
-- Toulon (19) and Amiens (31) get worse reviews than the other stores.
SET p21 = (
    SELECT IFF(
        AVG(IFF(store_id IN (19, 31), rating, NULL)) < AVG(IFF(store_id NOT IN (19, 31), rating, NULL)) - 0.4,
        'true', 'false'
    )
    FROM solenne_raw.feedback.reviews
);

-- --- Task graph ----------------------------------------------------------------------
SHOW TASKS IN SCHEMA solenne_admin.ops;
SET qid = LAST_QUERY_ID();
SET p22 = (
    SELECT LISTAGG("name" || ':' || "state", ',') WITHIN GROUP (ORDER BY "name")
    FROM TABLE(RESULT_SCAN($qid))
);

-- --- Load log (hand-off to dbt) -------------------------------------------------------
-- The second load above added nothing, but still logged its run.
SET p23 = (
    SELECT total_rows
    FROM solenne_admin.ops.raw_load_log
    ORDER BY run_finished_at DESC
    LIMIT 1
);

SHOW TABLES LIKE 'RAW_LOAD_LOG' IN SCHEMA solenne_admin.ops;
SET qid = LAST_QUERY_ID();
SET p24 = (SELECT "change_tracking" FROM TABLE(RESULT_SCAN($qid)));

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
        ('P01 second generation: periods produced', '0', $p01::VARCHAR),
        ('P02 second load: rows added', '0', COALESCE($p02, 0)::VARCHAR),
        ('P03 rows added by the second run', '0', $p03::VARCHAR),
        ('P04 ticket dates (first / last)', '2024-01-01 / ' || $yesterday::VARCHAR, $p04),
        ('P05 days without tickets', '0', $p05::VARCHAR),
        ('P06 duplicate ticket ids', '0', $p06::VARCHAR),
        ('P07 lines without a ticket', '0', $p07::VARCHAR),
        ('P08 tickets whose total differs from their lines', '0', $p08::VARCHAR),
        ('P09 tickets without load metadata', '0', $p09::VARCHAR),
        ('P10 stores', '44', $p10::VARCHAR),
        ('P11 products', '575', $p11::VARCHAR),
        ('P12 customers delivered twice', '0', $p12::VARCHAR),
        ('P13 busiest month (tickets per day)', '12', $p13::VARCHAR),
        ('P14 busiest weekday', 'Sat', $p14),
        ('P15 latest Sunday hour', '12', $p15::VARCHAR),
        ('P16 Toulon tickets during closure', '0', $p16::VARCHAR),
        ('P17 first Lyon Confluence ticket', '2025-03-01', $p17::VARCHAR),
        ('P18 best month for toys', '12', $p18::VARCHAR),
        ('P19 private label 20-45 % cheaper (median by sub-category)', 'true', $p19),
        ('P20 % customers without coordinates', '2', $p20::VARCHAR),
        ('P21 Toulon and Amiens rated lower', 'true', $p21),
        (
            'P22 tasks',
            'DAILY_GENERATE_FILES:started,DAILY_LOAD_RAW:started',
            $p22
        ),
        ('P23 load log: rows added by the last run', '0', $p23::VARCHAR),
        ('P24 load log: change tracking', 'ON', $p24)
)
ORDER BY check_name;
