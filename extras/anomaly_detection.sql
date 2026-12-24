-- =============================================================================
-- extras/anomaly_detection.sql
-- Finds the weeks in which a store sold far less than expected, with the
-- Snowflake ML function ANOMALY_DETECTION. The known case in the data: Toulon,
-- closed for works from 2 to 22 June 2025.
--
--   WEEKLY_STORE_SALES       table, sales per store and complete week
--   ANOMALY_TRAINING_WEEKS   view, weeks before May 2025: what "normal" is
--   ANOMALY_SCORED_WEEKS     view, May to July 2025: the weeks to judge
--   WEEKLY_SALES_DETECTOR    model, one series per store
--   WEEKLY_SALES_ANOMALIES   table, actual and expected sales of each scored week
--
-- Optional: scripts/install.sh does not run it. After the install:
--   snow sql -c <connection> -f extras/anomaly_detection.sql
--
-- Run as: a user with SOLENNE_DATA_SCIENTIST (the installer inherits it).
-- Everything is created in SOLENNE_APPS.ML and owned by that role.
-- Idempotent: every object is derived from the marts and replaced. A model
-- cannot be updated in place, only trained again.
--
-- Why weeks and not days: one day in one store is mostly noise (Toulon sells
-- about 720 € a day, with a standard deviation of 460 €), so a day at 0 € is
-- within the normal range. Seven days added up are stable enough for a week at
-- 0 € to stand out.
--
-- Cost: warehouse time only (SOLENNE_DS_WH, covered by the resource monitor),
-- no AI credits. The query tag solenne_ml shows it in MONITORING.QUERY_CREDITS.
-- =============================================================================

USE ROLE solenne_data_scientist;
USE SECONDARY ROLES NONE;
USE WAREHOUSE solenne_ds_wh;
USE SCHEMA solenne_apps.ml;
ALTER SESSION SET QUERY_TAG = 'solenne_ml';

-- -----------------------------------------------------------------------------
-- Input. A copy of the mart, not a view on it: the mart has a row access policy
-- that depends on the role in session, and the ML function runs in its own
-- context. The copy is taken as SOLENNE_DATA_SCIENTIST, who sees every region.
-- It has no policy of its own: only the readers of SOLENNE_APPS.ML can see it.
-- The mart has a row for days without sales, so a closed week is a week at 0 €
-- and not a missing week. COUNT(*) = 7 leaves out the current week and the week
-- of a store's opening. Weeks start on Monday, whatever WEEK_START is.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE solenne_apps.ml.weekly_store_sales
COMMENT = 'Sales per store and complete week (Monday to Sunday), weeks without sales included'
AS
SELECT
    store_id,
    store_name,
    region,
    DATEADD('day', 1 - DAYOFWEEKISO(date_day), date_day)::TIMESTAMP_NTZ AS week_start,
    SUM(sales_amount)::FLOAT AS sales_amount
FROM solenne_analytics.marts.daily_store_sales
GROUP BY ALL
HAVING COUNT(*) = 7;

-- The ML function reads any extra column as an explanatory variable: the views
-- keep the series, the date and the value only. A store needs a year of history
-- to be judged, which leaves out Lyon Confluence (opened in March 2025).
CREATE OR REPLACE VIEW solenne_apps.ml.anomaly_training_weeks
COMMENT = 'Weeks before May 2025, for stores with at least 52 of them'
AS
SELECT
    store_id::VARIANT AS store_series,
    week_start,
    sales_amount
FROM solenne_apps.ml.weekly_store_sales
WHERE week_start < '2025-05-01'
QUALIFY COUNT(*) OVER (PARTITION BY store_id) >= 52;

-- The weeks to judge must come after the training weeks.
CREATE OR REPLACE VIEW solenne_apps.ml.anomaly_scored_weeks
COMMENT = 'Weeks from May to July 2025, for the stores in ANOMALY_TRAINING_WEEKS'
AS
SELECT
    store_id::VARIANT AS store_series,
    week_start,
    sales_amount
FROM solenne_apps.ml.weekly_store_sales
WHERE week_start >= '2025-05-01'
    AND week_start < '2025-08-01'
    AND store_id IN (SELECT t.store_series::NUMBER FROM solenne_apps.ml.anomaly_training_weeks AS t);

-- -----------------------------------------------------------------------------
-- Train, then score. An empty LABEL_COLNAME means unsupervised: no past week is
-- marked as abnormal. prediction_interval 0.99 should leave about 1 normal week
-- in 100 outside the bounds. In practice it flagged 40 weeks out of 559 (7 %)
-- when this script was tested: with 70 weeks of history per store, the bounds
-- are too narrow. A flag alone is therefore not enough to call a week abnormal.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE SNOWFLAKE.ML.ANOMALY_DETECTION weekly_sales_detector(
    INPUT_DATA => TABLE(anomaly_training_weeks),
    SERIES_COLNAME => 'STORE_SERIES',
    TIMESTAMP_COLNAME => 'WEEK_START',
    TARGET_COLNAME => 'SALES_AMOUNT',
    LABEL_COLNAME => ''
);

-- IS_DROP adds a business threshold to the statistical one: below the lower
-- bound AND less than half of the expected sales. That is what a closed store or
-- a missing file looks like. In the test it cut 27 low weeks to 6, Toulon's 3
-- among them. The threshold was chosen after seeing those results: on real data,
-- set it with the people who will handle the alarms.
CREATE OR REPLACE TABLE solenne_apps.ml.weekly_sales_anomalies
COMMENT = 'Actual and expected weekly sales per store, May to July 2025; IS_DROP marks weeks below the lower bound and below half of the expected sales'
AS
WITH scored AS (
    SELECT
        series::NUMBER AS store_id,
        ts AS week_start,
        y AS sales_amount,
        forecast AS expected_amount,
        lower_bound,
        upper_bound,
        is_anomaly
    FROM TABLE(weekly_sales_detector!DETECT_ANOMALIES(
        INPUT_DATA => TABLE(anomaly_scored_weeks),
        SERIES_COLNAME => 'STORE_SERIES',
        TIMESTAMP_COLNAME => 'WEEK_START',
        TARGET_COLNAME => 'SALES_AMOUNT',
        CONFIG_OBJECT => {'prediction_interval': 0.99}
    ))
)

SELECT
    w.store_id,
    w.store_name,
    w.region,
    s.week_start::DATE AS week_start,
    s.sales_amount,
    s.expected_amount,
    s.lower_bound,
    s.upper_bound,
    s.is_anomaly,
    s.is_anomaly
    AND s.sales_amount < s.lower_bound
    AND s.sales_amount < 0.5 * s.expected_amount AS is_drop
FROM scored AS s
INNER JOIN solenne_apps.ml.weekly_store_sales AS w
    ON s.store_id = w.store_id AND s.week_start = w.week_start;

-- -----------------------------------------------------------------------------
-- Result. The first table counts what was scored (43 stores x 13 weeks = 559);
-- the second lists the drops, the largest first. A statistical alarm is a
-- question, not an answer: a person still has to say why the store sold less.
-- -----------------------------------------------------------------------------
SELECT
    COUNT(DISTINCT store_id) AS stores_scored,
    COUNT(*) AS weeks_scored,
    COUNT_IF(is_anomaly) AS weeks_flagged,
    COUNT_IF(is_drop) AS drops,
    COUNT_IF(is_drop AND store_name = 'Toulon') AS toulon_drops
FROM solenne_apps.ml.weekly_sales_anomalies;

SELECT
    store_name,
    week_start,
    ROUND(sales_amount) AS sales_amount,
    ROUND(expected_amount) AS expected_amount,
    ROUND(lower_bound) AS lower_bound
FROM solenne_apps.ml.weekly_sales_anomalies
WHERE is_drop
ORDER BY expected_amount - sales_amount DESC;
