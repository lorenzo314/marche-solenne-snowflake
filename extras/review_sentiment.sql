-- =============================================================================
-- extras/review_sentiment.sql
-- What do customers complain about? Two Cortex AI functions read the French
-- review texts: AI_SENTIMENT gives the overall tone, AI_CLASSIFY the main
-- complaint. Ratings say THAT a store has a problem, texts can say WHICH one.
--
--   REVIEW_TEXT_SENTIMENT  table, overall sentiment, one row per distinct text
--   REVIEW_TEXT_COMPLAINT  table, main complaint of the texts that are not positive
--   REVIEW_SCORES          view, one row per review: rating, sentiment, complaint
--
-- Why not the aspects of AI_SENTIMENT (staff, prices, cleanliness...), which do
-- both in one call? They were tried first. On these texts the function often
-- marked an aspect the text does not mention as negative instead of unknown: 39
-- of the 74 complaints it reported were wrong, and it found complaints about
-- cleanliness where no text has any. Simulated data has a known answer, so such
-- errors show; on real reviews, check a sample by hand.
--
-- Optional: scripts/install.sh does not run it. After the install:
--   snow sql -c <connection> -f extras/review_sentiment.sql
--
-- Needs, on the account:
--   1. AI functions. On a trial account they stay off until a payment card is
--      added (this does not end the trial).
--   2. A region that serves the two functions, or cross-region inference. Check with:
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

-- -----------------------------------------------------------------------------
-- Step 1: overall sentiment (positive, negative, mixed or neutral).
-- IF NOT EXISTS: the scores are paid for, a re-run must keep them. The functions
-- return NULL for a text they could not process: those are deleted and retried.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS solenne_apps.ml.review_text_sentiment (
    review_text VARCHAR NOT NULL COMMENT 'Distinct review text (French)',
    sentiment VARCHAR COMMENT 'Overall sentiment (AI_SENTIMENT)',
    scored_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP() COMMENT 'When the text was scored'
)
COMMENT = 'Overall sentiment of each distinct review text, scored once';

DELETE FROM solenne_apps.ml.review_text_sentiment
WHERE sentiment IS NULL;

INSERT INTO solenne_apps.ml.review_text_sentiment (review_text, sentiment)
SELECT
    new_texts.review_text,
    AI_SENTIMENT(new_texts.review_text):categories[0]:sentiment::VARCHAR AS sentiment
FROM (
    SELECT DISTINCT r.review_text
    FROM solenne_analytics.core.fct_reviews AS r
    LEFT JOIN solenne_apps.ml.review_text_sentiment AS s ON r.review_text = s.review_text
    WHERE r.review_text IS NOT NULL AND s.review_text IS NULL
) AS new_texts;

-- -----------------------------------------------------------------------------
-- Step 2: main complaint, only for texts that are not positive. AI_CLASSIFY must
-- pick one label. French labels for French texts; the view translates them.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS solenne_apps.ml.review_text_complaint (
    review_text VARCHAR NOT NULL COMMENT 'Distinct review text (French), not positive',
    complaint_fr VARCHAR COMMENT 'Main complaint (AI_CLASSIFY), French label',
    scored_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP() COMMENT 'When the text was scored'
)
COMMENT = 'Main complaint of each distinct review text that is not positive, scored once';

DELETE FROM solenne_apps.ml.review_text_complaint
WHERE complaint_fr IS NULL;

INSERT INTO solenne_apps.ml.review_text_complaint (review_text, complaint_fr)
SELECT
    new_texts.review_text,
    AI_CLASSIFY(
        new_texts.review_text,
        ['Attente en caisse', 'Prix', 'Qualité des produits', 'Accueil du personnel', 'Rayons vides', 'Parking'],
        { 'task_description': 'Motif principal de mécontentement d''un client de supermarché' }
    ):labels[0]::VARCHAR AS complaint_fr
FROM (
    SELECT s.review_text
    FROM solenne_apps.ml.review_text_sentiment AS s
    LEFT JOIN solenne_apps.ml.review_text_complaint AS c ON s.review_text = c.review_text
    WHERE s.sentiment <> 'positive' AND c.review_text IS NULL
) AS new_texts;

CREATE OR REPLACE VIEW solenne_apps.ml.review_scores
COMMENT = 'One row per review: rating, overall sentiment and main complaint (NULL if positive) of its text'
AS
SELECT
    r.review_id,
    r.review_date,
    r.store_id,
    d.store_name,
    d.region,
    r.rating,
    s.sentiment,
    CASE c.complaint_fr
        WHEN 'Attente en caisse' THEN 'Checkout wait'
        WHEN 'Prix' THEN 'Prices'
        WHEN 'Qualité des produits' THEN 'Product quality'
        WHEN 'Accueil du personnel' THEN 'Staff'
        WHEN 'Rayons vides' THEN 'Empty shelves'
        WHEN 'Parking' THEN 'Parking'
    END AS complaint
FROM solenne_analytics.core.fct_reviews AS r
INNER JOIN solenne_analytics.core.dim_stores AS d ON r.store_id = d.store_id
INNER JOIN solenne_apps.ml.review_text_sentiment AS s ON r.review_text = s.review_text
LEFT JOIN solenne_apps.ml.review_text_complaint AS c ON r.review_text = c.review_text;

-- -----------------------------------------------------------------------------
-- Result 1: does the sentiment agree with the rating the customer gave?
-- -----------------------------------------------------------------------------
SELECT
    rating,
    COUNT_IF(sentiment = 'positive') AS positive,
    COUNT_IF(sentiment = 'mixed') AS mixed,
    COUNT_IF(sentiment = 'neutral') AS neutral,
    COUNT_IF(sentiment = 'negative') AS negative
FROM solenne_apps.ml.review_scores
GROUP BY rating
ORDER BY rating;

-- -----------------------------------------------------------------------------
-- Result 2: is the complaint the right one? Each simulated text that is not
-- positive holds one complaint, recognisable by its wording: the known answer.
-- "Quelques ruptures sur le frais" (out of stock) counts as empty shelves.
-- -----------------------------------------------------------------------------
WITH answers AS (
    SELECT
        complaint_fr,
        CASE
            WHEN CONTAINS(review_text, 'Prix en hausse') THEN 'Prix'
            WHEN CONTAINS(review_text, 'prix ont augmenté') THEN 'Prix'
            WHEN CONTAINS(review_text, 'Attente') THEN 'Attente en caisse'
            WHEN CONTAINS(review_text, 'trop peu de caisses') THEN 'Attente en caisse'
            WHEN CONTAINS(review_text, 'peu aimable') THEN 'Accueil du personnel'
            WHEN CONTAINS(review_text, 'moitié vides') THEN 'Rayons vides'
            WHEN CONTAINS(review_text, 'ruptures') THEN 'Rayons vides'
            WHEN CONTAINS(review_text, 'qualité décevante') THEN 'Qualité des produits'
            WHEN CONTAINS(review_text, 'souvent plein') THEN 'Parking'
        END AS known_answer
    FROM solenne_apps.ml.review_text_complaint
)

SELECT
    known_answer,
    COUNT(*) AS texts,
    COUNT_IF(complaint_fr = known_answer) AS correct,
    LISTAGG(DISTINCT IFF(complaint_fr = known_answer, NULL, complaint_fr), ', ') AS wrong_answers
FROM answers
GROUP BY known_answer
ORDER BY known_answer;

-- -----------------------------------------------------------------------------
-- Result 3: complaints per 100 reviews. Toulon and Amiens get more negative
-- reviews by design. The simulator draws the reasons at random and the two stores
-- have about 150 reviews together: do not read much into one line.
-- -----------------------------------------------------------------------------
WITH reviews AS (
    SELECT
        complaint,
        store_name IN ('Toulon', 'Amiens') AS is_watched
    FROM solenne_apps.ml.review_scores
),

totals AS (
    SELECT
        COUNT_IF(is_watched) AS watched_reviews,
        COUNT_IF(NOT is_watched) AS other_reviews
    FROM reviews
)

SELECT
    r.complaint,
    ROUND(100 * COUNT_IF(r.is_watched) / MAX(t.watched_reviews), 1) AS toulon_amiens_per_100,
    ROUND(100 * COUNT_IF(NOT r.is_watched) / MAX(t.other_reviews), 1) AS other_stores_per_100
FROM reviews AS r
CROSS JOIN totals AS t
WHERE r.complaint IS NOT NULL
GROUP BY r.complaint
ORDER BY other_stores_per_100 DESC;
