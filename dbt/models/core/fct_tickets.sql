-- Till tickets, one row per ticket. Incremental: each build merges only the
-- rows loaded since the previous build (RAW load time), so a daily run
-- processes one new day.
{{
    config(
        materialized='incremental',
        unique_key='ticket_id',
        incremental_strategy='merge'
    )
}}

SELECT
    ticket_id,
    ticket_date,
    ticket_ts,
    store_id,
    customer_id,
    customer_id IS NOT NULL AS is_loyalty_ticket,
    sales_channel,
    item_count,
    total_amount,
    loaded_at
FROM {{ ref('stg_pos__tickets') }}
{% if is_incremental() %}
WHERE loaded_at > (SELECT MAX(loaded_at) FROM {{ this }})
{% endif %}
