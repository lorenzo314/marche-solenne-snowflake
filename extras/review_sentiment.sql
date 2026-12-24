-- =============================================================================
-- extras/review_sentiment.sql
-- What do customers complain about? Scores the French review texts with the
-- Cortex AI function AI_SENTIMENT, overall and for seven aspects (staff, prices,
-- checkout...). Ratings say THAT a store has a problem, texts can say WHICH one.
--
--   REVIEW_TEXT_SENTIMENT  table, one row per distinct text, scored once
--   REVIEW_ASPECTS         view, one row per review and aspect
--
-- Optional: scripts/install.sh does not run it. After the install:
--   snow sql -c <connection> -f extras/review_sentiment.sql
--
-- Needs, on the account:
--   1. AI functions. On a trial account they stay off until a payment card is
--      added (this does not end the trial).
--   2. A region that serves AI_SENTIMENT, or cross-region inference. Check with:
--        SHOW PARAMETERS LIKE 'CORTEX_ENABLED_CROSS_REGION' IN ACCOUNT;
--      If the value is DISABLED and this script fails for that reason, an
--      ACCOUNTADMIN can allow it, for example within the EU:
--        ALTER ACCOUNT SET CORTEX_ENABLED_CROSS_REGION = 'AWS_EU';
--      The review texts are then processed in another region (and stored only in
--      yours). That is a decision for the account's owner: this repository does
--      not change account parameters. Tested from AWS Paris with AWS_EU.
--
-- Run as: a user with SOLENNE_DATA_SCIENTIST (the installer inherits it).
-- Everything is created in SOLENNE_APPS.ML and owned by that role.
-- Idempotent: a text already scored is never sent again, so a second run makes
-- no AI call unless new texts have arrived.
--
-- Cost: AI credits per token, on top of the warehouse and NOT covered by the
-- resource monitor. The 3 000 reviews hold only 60 distinct texts, so the script
-- scores texts, not reviews: 50 times fewer calls. Real reviews repeat less, but
-- the rule stays: never pay twice for the same text. The query tag solenne_ai
-- shows the cost in SOLENNE_ADMIN.MONITORING.AI_CREDITS.
-- =============================================================================

USE ROLE solenne_data_scientist;
USE SECONDARY ROLES NONE;
USE WAREHOUSE solenne_ds_wh;
USE SCHEMA solenne_apps.ml;
ALTER SESSION SET QUERY_TAG = 'solenne_ai';

-- IF NOT EXISTS: the scores are paid for, a re-run must keep them.
CREATE TABLE IF NOT EXISTS solenne_apps.ml.review_text_sentiment (
    review_text VARCHAR NOT NULL COMMENT 'Distinct review text (French)',
    sentiment VARIANT COMMENT 'Result of AI_SENTIMENT: overall and one entry per aspect',
    scored_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP() COMMENT 'When the text was scored'
)
COMMENT = 'Sentiment of each distinct review text (AI_SENTIMENT), scored once';

-- AI_SENTIMENT returns NULL for a text it could not process: try those again.
DELETE FROM solenne_apps.ml.review_text_sentiment
WHERE sentiment IS NULL;

-- Aspects may be in English although the texts are in French.
INSERT INTO solenne_apps.ml.review_text_sentiment (review_text, sentiment)
SELECT
    new_texts.review_text,
    AI_SENTIMENT(
        new_texts.review_text,
        ['staff', 'checkout wait', 'prices', 'fresh products', 'shelves', 'cleanliness', 'parking']
    ) AS sentiment
FROM (
    SELECT DISTINCT r.review_text
    FROM solenne_analytics.core.fct_reviews AS r
    LEFT JOIN solenne_apps.ml.review_text_sentiment AS s ON r.review_text = s.review_text
    WHERE r.review_text IS NOT NULL AND s.review_text IS NULL
) AS new_texts;

-- An aspect the text does not mention comes back as 'unknown': left out here.
CREATE OR REPLACE VIEW solenne_apps.ml.review_aspects
COMMENT = 'Sentiment per review and aspect (overall included); aspects not mentioned are left out'
AS
SELECT
    r.review_id,
    r.review_date,
    r.store_id,
    d.store_name,
    d.region,
    r.rating,
    c.value:name::VARCHAR AS aspect,
    c.value:sentiment::VARCHAR AS sentiment
FROM solenne_analytics.core.fct_reviews AS r
INNER JOIN solenne_analytics.core.dim_stores AS d ON r.store_id = d.store_id
INNER JOIN solenne_apps.ml.review_text_sentiment AS s ON r.review_text = s.review_text
CROSS JOIN LATERAL FLATTEN(INPUT => s.sentiment:categories) AS c
WHERE c.value:sentiment::VARCHAR <> 'unknown';

-- -----------------------------------------------------------------------------
-- Result 1: coverage. Every distinct text has a score.
-- -----------------------------------------------------------------------------
SELECT
    COUNT(*) AS texts_scored,
    COUNT_IF(sentiment IS NULL) AS texts_failed,
    MAX(scored_at) AS last_scored_at
FROM solenne_apps.ml.review_text_sentiment;

-- -----------------------------------------------------------------------------
-- Result 2: does the model agree with the customer? The rating is the known
-- answer: test an AI function against one before using its output.
-- -----------------------------------------------------------------------------
SELECT
    rating,
    COUNT_IF(sentiment = 'positive') AS positive,
    COUNT_IF(sentiment = 'mixed') AS mixed,
    COUNT_IF(sentiment = 'neutral') AS neutral,
    COUNT_IF(sentiment = 'negative') AS negative
FROM solenne_apps.ml.review_aspects
WHERE aspect = 'overall'
GROUP BY rating
ORDER BY rating;

-- -----------------------------------------------------------------------------
-- Result 3: negative mentions per 100 reviews, by aspect. Toulon and Amiens get
-- more negative reviews by design. The simulator draws the reasons at random, so
-- with 60 to 80 reviews per store, differences between aspects are mostly noise.
-- -----------------------------------------------------------------------------
WITH mentions AS (
    SELECT
        aspect,
        IFF(store_name IN ('Toulon', 'Amiens'), 'watched', 'other') AS store_group,
        COUNT_IF(sentiment = 'negative') AS negative_mentions
    FROM solenne_apps.ml.review_aspects
    WHERE aspect <> 'overall'
    GROUP BY ALL
),

reviews AS (
    SELECT
        IFF(store_name IN ('Toulon', 'Amiens'), 'watched', 'other') AS store_group,
        COUNT(DISTINCT review_id) AS review_count
    FROM solenne_apps.ml.review_aspects
    GROUP BY ALL
)

SELECT
    m.aspect,
    ROUND(100 * SUM(IFF(m.store_group = 'watched', m.negative_mentions / r.review_count, 0)), 1)
        AS toulon_amiens_per_100,
    ROUND(100 * SUM(IFF(m.store_group = 'other', m.negative_mentions / r.review_count, 0)), 1)
        AS other_stores_per_100
FROM mentions AS m
INNER JOIN reviews AS r ON m.store_group = r.store_group
GROUP BY m.aspect
ORDER BY other_stores_per_100 DESC;
