-- =============================================================================
-- tests/sql/phase6_checks.sql
-- Checks the optional extras: anomaly detection, sales forecast, review
-- sentiment, their owner and who can read them.
--
-- Run as: the installer (ACCOUNTADMIN), after the three scripts in extras/:
--   snow sql -c <connection> -f tests/sql/phase6_checks.sql
-- Read-only (SHOW and SELECT), no AI call. It stops with an error if one of
-- the scripts has not been run: its tables do not exist.
--
-- The models are not fully repeatable, so X05, X08 and X09 accept a range.
-- X10 reads SNOWFLAKE.ACCOUNT_USAGE, which lags: it may FAIL for a while after
-- the first run of extras/review_sentiment.sql.
--
-- Output: the LAST result is a table with one line per check and a
-- PASS/FAIL column.
-- =============================================================================

USE ROLE solenne_platform_admin;
USE WAREHOUSE solenne_bi_wh;  -- RESULT_SCAN needs a running warehouse
USE SECONDARY ROLES NONE;

-- --- Objects and access ------------------------------------------------------------------
SHOW TABLES IN SCHEMA solenne_apps.ml;
SET qid = LAST_QUERY_ID();
SET x01 = (
    SELECT COUNT(*) || ' tables, owner ' || LISTAGG(DISTINCT "owner", ',')
    FROM TABLE(RESULT_SCAN($qid))
);

-- The ML tables hold every region without a row access policy: only the data
-- scientist role may hold these access roles (the platform admin inherits it).
SHOW GRANTS OF DATABASE ROLE solenne_apps.ar_ml_r;  -- noqa: CP02
SET qid_r = LAST_QUERY_ID();
SHOW GRANTS OF DATABASE ROLE solenne_apps.ar_ml_rw;  -- noqa: CP02
SET qid_rw = LAST_QUERY_ID();
SET x02 = (
    SELECT LISTAGG(DISTINCT grantee_name, ',') WITHIN GROUP (ORDER BY grantee_name)
    FROM (
        SELECT "grantee_name" AS grantee_name
        FROM TABLE(RESULT_SCAN($qid_r))
        WHERE "granted_to" = 'ROLE'
        UNION ALL
        SELECT "grantee_name" AS grantee_name
        FROM TABLE(RESULT_SCAN($qid_rw))
        WHERE "granted_to" = 'ROLE'
    )
);

-- --- Anomaly detection ---------------------------------------------------------------------
SET x03 = (
    SELECT COUNT(DISTINCT store_id) || ' stores, ' || COUNT(*) || ' weeks'
    FROM solenne_apps.ml.weekly_sales_anomalies
);
SET x04 = (
    SELECT LISTAGG(week_start::VARCHAR, ',') WITHIN GROUP (ORDER BY week_start)
    FROM solenne_apps.ml.weekly_sales_anomalies
    WHERE is_drop AND store_name = 'Toulon'
);
SET x05 = (
    SELECT IFF(COUNT_IF(is_drop) <= 10, 'true', 'false')
    FROM solenne_apps.ml.weekly_sales_anomalies
);

-- --- Forecast ------------------------------------------------------------------------------
-- The baseline comes from the data alone, so its error is exact.
SET x06 = (
    SELECT
        COUNT(model_amount) || ' weeks, baseline error '
        || ROUND(100 * AVG(ABS(last_year_amount - actual_amount) / actual_amount), 1) || ' %'
    FROM solenne_apps.ml.sales_forecast_backtest
);

-- --- Review sentiment ----------------------------------------------------------------------
-- Reviews without a sentiment, or not positive and without a complaint.
SET x07 = (
    SELECT COUNT_IF(s.sentiment IS NULL OR (s.sentiment <> 'positive' AND s.complaint IS NULL))
    FROM solenne_analytics.core.fct_reviews AS r
    LEFT JOIN solenne_apps.ml.review_scores AS s ON r.review_id = s.review_id
);
-- Sentiment against rating: at least 95 % of the ratings 4 and 5 are positive,
-- none of the ratings 1 and 2 is.
SET x08 = (
    SELECT
        IFF(
            COUNT_IF(rating >= 4 AND sentiment = 'positive') >= 0.95 * COUNT_IF(rating >= 4)
            AND COUNT_IF(rating <= 2 AND sentiment = 'positive') = 0,
            'true', 'false'
        )
    FROM solenne_apps.ml.review_scores
);
-- Complaint against the simulator's wording, on the texts with a single possible
-- answer (extras/review_sentiment.sql, result 2, has them all).
SET x09 = (
    SELECT
        IFF(
            COUNT_IF(
                (CONTAINS(review_text, 'Prix en hausse') AND complaint_fr = 'Prix')
                OR (CONTAINS(review_text, 'Attente') AND complaint_fr = 'Attente en caisse')
                OR (CONTAINS(review_text, 'peu aimable') AND complaint_fr = 'Accueil du personnel')
                OR (CONTAINS(review_text, 'moitié vides') AND complaint_fr = 'Rayons vides')
                OR (CONTAINS(review_text, 'souvent plein') AND complaint_fr = 'Parking')
            ) >= 19,
            'true', 'false'
        )
    FROM solenne_apps.ml.review_text_complaint
);

-- --- AI cost -------------------------------------------------------------------------------
SET x10 = (
    SELECT LISTAGG(DISTINCT UPPER(function_name), ',') WITHIN GROUP (ORDER BY UPPER(function_name))
    FROM solenne_admin.monitoring.ai_credits
    WHERE query_tag = 'solenne_ai'
);

-- --- Result ------------------------------------------------------------------------------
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
        ('X01 ML schema: tables and owner', '6 tables, owner SOLENNE_DATA_SCIENTIST', COALESCE($x01, '')),
        ('X02 roles that can read the ML tables', 'SOLENNE_DATA_SCIENTIST', COALESCE($x02, '')),
        ('X03 anomalies: what was scored', '43 stores, 559 weeks', COALESCE($x03, '')),
        ('X04 anomalies: Toulon closure found', '2025-06-02,2025-06-09,2025-06-16', COALESCE($x04, '')),
        ('X05 anomalies: 10 drops at most', 'true', COALESCE($x05, '')),
        ('X06 forecast: weeks compared, baseline', '8 weeks, baseline error 2.1 %', COALESCE($x06, '')),
        ('X07 reviews: not scored', '0', $x07::VARCHAR),
        ('X08 reviews: sentiment agrees with the rating', 'true', COALESCE($x08, '')),
        ('X09 reviews: at least 19 of 21 known complaints found', 'true', COALESCE($x09, '')),
        ('X10 AI_CREDITS: functions used', 'AI_CLASSIFY,AI_SENTIMENT', COALESCE($x10, ''))
)
ORDER BY check_name;
