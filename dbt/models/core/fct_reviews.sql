-- Customer reviews, one row per review, with the delay since the visit.
-- Incremental on load time.
{{
    config(
        materialized='incremental',
        unique_key='review_id',
        incremental_strategy='merge'
    )
}}

WITH reviews AS (
    SELECT * FROM {{ ref('stg_feedback__reviews') }}
    {% if is_incremental() %}
    WHERE loaded_at > (SELECT MAX(loaded_at) FROM {{ this }})
    {% endif %}
),

tickets AS (
    SELECT
        ticket_id,
        ticket_date
    FROM {{ ref('stg_pos__tickets') }}
)

SELECT
    r.review_id,
    r.review_date,
    r.ticket_id,
    t.ticket_date,
    DATEDIFF('day', t.ticket_date, r.review_date) AS days_after_visit,
    r.store_id,
    r.customer_id,
    r.rating,
    r.rating <= 2 AS is_negative,
    r.review_text,
    r.loaded_at
FROM reviews AS r
INNER JOIN tickets AS t ON r.ticket_id = t.ticket_id
