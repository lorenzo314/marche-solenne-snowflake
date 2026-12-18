-- Ticket lines, one row per product on a ticket, with the ticket's date,
-- store, customer and channel so most analyses need no join.
-- Incremental on the lines' own load time.
{{
    config(
        materialized='incremental',
        unique_key='ticket_line_id',
        incremental_strategy='merge'
    )
}}

WITH lines AS (
    SELECT * FROM {{ ref('stg_pos__ticket_lines') }}
    {% if is_incremental() %}
    WHERE loaded_at > (SELECT MAX(loaded_at) FROM {{ this }})
    {% endif %}
),

tickets AS (
    SELECT * FROM {{ ref('stg_pos__tickets') }}
)

SELECT
    l.ticket_line_id,
    l.ticket_id,
    l.line_number,
    t.ticket_date,
    t.store_id,
    t.customer_id,
    t.sales_channel,
    l.product_id,
    l.quantity,
    l.unit_price,
    l.discount_rate,
    ROUND(l.quantity * l.unit_price, 2) AS gross_amount,
    ROUND(l.quantity * l.unit_price, 2) - l.line_amount AS discount_amount,
    l.line_amount,
    l.loaded_at
FROM lines AS l
INNER JOIN tickets AS t ON l.ticket_id = t.ticket_id
