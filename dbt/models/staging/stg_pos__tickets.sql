-- Till tickets, one row per ticket. The sales channel gets its English label;
-- the value as sent by the till stays in sales_channel_source.
WITH tickets AS (
    SELECT * FROM {{ source('pos', 'tickets') }}
),

channel_labels AS (
    SELECT
        source_value,
        label
    FROM {{ ref('value_labels') }}
    WHERE domain = 'sales_channel'
)

SELECT
    t.ticket_id,
    t.ticket_date,
    t.ticket_ts,
    t.store_id,
    t.customer_id,
    t.channel AS sales_channel_source,
    cl.label AS sales_channel,
    t.item_count,
    t.total_amount,
    t._source_file AS source_file,
    t._loaded_at AS loaded_at
FROM tickets AS t
LEFT JOIN channel_labels AS cl ON t.channel = cl.source_value
