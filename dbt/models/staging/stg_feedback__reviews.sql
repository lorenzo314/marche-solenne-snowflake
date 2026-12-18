-- Customer reviews, one row per review. The text stays in French (the
-- optional Cortex step of phase 6 scores its sentiment).
SELECT
    review_id,
    ticket_id,
    customer_id,
    store_id,
    review_date,
    rating,
    review_text,
    _source_file AS source_file,
    _loaded_at AS loaded_at
FROM {{ source('feedback', 'reviews') }}
