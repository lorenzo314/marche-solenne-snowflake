-- =============================================================================
-- extras/sales_forecast.sql
-- Is the Snowflake ML function FORECAST better than a simple rule? Forecasts
-- eight weeks that are already known, the December 2026 peak included, and
-- compares the result with "the same week last year".
--
--   WEEKLY_CHAIN_SALES       table, sales of the whole chain per complete week
--   FORECAST_TRAINING_WEEKS  view, the weeks before 26 October 2026
--   WEEKLY_SALES_FORECASTER  model
--   SALES_FORECAST_BACKTEST  table, for the 8 weeks from 26 October to
--                            20 December 2026: actual sales and both forecasts
--
-- Optional: scripts/install.sh does not run it. After the install:
--   snow sql -c <connection> -f extras/sales_forecast.sql
--
-- Run as: a user with SOLENNE_DATA_SCIENTIST (the installer inherits it).
-- Everything is created in SOLENNE_APPS.ML and owned by that role.
-- Idempotent: every object is derived from the marts and replaced. The dates are
-- fixed, so a later run compares the same weeks.
--
-- Why a baseline: an error of 5 % means little alone. The same week last year
-- costs nothing to compute, so a model is only worth running if it beats it.
--
-- Result (24 December 2026): it does not. Average weekly error 4.3 % for the
-- model, 2.1 % for the same week last year; both are too low in total (-3.2 % and
-- -1.9 %). The chain's year repeats itself closely and the model has seen only
-- two Decembers. This is one test on eight weeks, not a verdict on the function.
-- The model was not tuned afterwards: tuning it on the weeks used to judge it
-- would make the comparison meaningless.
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
-- Input: a copy of the mart, for the reason given in anomaly_detection.sql (the
-- mart's row access policy). Weeks start on Monday; the current week is left out.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE solenne_apps.ml.weekly_chain_sales
COMMENT = 'Sales of the whole chain per complete week (Monday to Sunday)'
AS
SELECT
    DATEADD('day', 1 - DAYOFWEEKISO(date_day), date_day)::TIMESTAMP_NTZ AS week_start,
    SUM(sales_amount)::FLOAT AS sales_amount
FROM solenne_analytics.marts.daily_store_sales
GROUP BY ALL
HAVING COUNT(DISTINCT date_day) = 7;

CREATE OR REPLACE VIEW solenne_apps.ml.forecast_training_weeks
COMMENT = 'Weeks before 26 October 2026: what the forecast model may know'
AS
SELECT
    week_start,
    sales_amount
FROM solenne_apps.ml.weekly_chain_sales
WHERE week_start < '2026-10-26';

-- -----------------------------------------------------------------------------
-- Train on the past, forecast the next 8 weeks, then put the actual sales and
-- the same week last year (52 weeks earlier, so Monday to Sunday too) next to it.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE SNOWFLAKE.ML.FORECAST weekly_sales_forecaster(
    INPUT_DATA => TABLE(forecast_training_weeks),
    TIMESTAMP_COLNAME => 'WEEK_START',
    TARGET_COLNAME => 'SALES_AMOUNT'
);

CREATE OR REPLACE TABLE solenne_apps.ml.sales_forecast_backtest
COMMENT = 'Chain sales, 26 October to 20 December 2026: actual, ML forecast (95 % interval), same week last year'
AS
WITH model AS (
    SELECT
        ts::DATE AS week_start,
        forecast AS model_amount,
        lower_bound,
        upper_bound
    FROM TABLE(weekly_sales_forecaster!FORECAST(FORECASTING_PERIODS => 8))
)

SELECT
    m.week_start,
    a.sales_amount AS actual_amount,
    m.model_amount,
    m.lower_bound,
    m.upper_bound,
    l.sales_amount AS last_year_amount
FROM model AS m
INNER JOIN solenne_apps.ml.weekly_chain_sales AS a
    ON m.week_start = a.week_start::DATE
INNER JOIN solenne_apps.ml.weekly_chain_sales AS l
    ON m.week_start = DATEADD('week', 52, l.week_start)::DATE;

-- -----------------------------------------------------------------------------
-- Result. The first table shows the 8 weeks, the second the score of each method:
--   AVERAGE_ERROR_PCT  mean of the weekly errors, whatever their direction
--   TOTAL_ERROR_PCT    error on the 8 weeks together; negative = forecast too low
-- -----------------------------------------------------------------------------
SELECT
    week_start,
    ROUND(actual_amount) AS actual_amount,
    ROUND(model_amount) AS model_amount,
    ROUND(lower_bound) AS lower_bound,
    ROUND(upper_bound) AS upper_bound,
    ROUND(last_year_amount) AS last_year_amount
FROM solenne_apps.ml.sales_forecast_backtest
ORDER BY week_start;

WITH forecasts AS (
    SELECT
        'ML forecast' AS method,
        actual_amount,
        model_amount AS forecast_amount
    FROM solenne_apps.ml.sales_forecast_backtest

    UNION ALL

    SELECT
        'Same week last year' AS method,
        actual_amount,
        last_year_amount AS forecast_amount
    FROM solenne_apps.ml.sales_forecast_backtest
)

SELECT
    method,
    COUNT(*) AS weeks_compared,
    ROUND(100 * AVG(ABS(forecast_amount - actual_amount) / actual_amount), 1) AS average_error_pct,
    ROUND(100 * (SUM(forecast_amount) / SUM(actual_amount) - 1), 1) AS total_error_pct
FROM forecasts
GROUP BY method
ORDER BY average_error_pct;
