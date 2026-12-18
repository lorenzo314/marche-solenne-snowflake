-- Reviews per store and month (months with at least one review).
-- Row access: REGION_RAP on region.
SELECT
    DATE_TRUNC('month', r.review_date) AS month_start,
    s.store_id,
    s.store_name,
    s.region,
    COUNT(*) AS review_count,
    ROUND(AVG(r.rating), 2) AS average_rating,
    COUNT_IF(r.is_negative) AS negative_review_count,
    ROUND(COUNT_IF(r.is_negative) / COUNT(*), 3) AS negative_review_share
FROM {{ ref('fct_reviews') }} AS r
INNER JOIN {{ ref('dim_stores') }} AS s ON r.store_id = s.store_id
GROUP BY ALL
