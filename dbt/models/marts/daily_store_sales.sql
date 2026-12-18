-- Sales per store and day, including days without any sale (closed for
-- works, before a late opening): zero rows make gaps visible to charts and to
-- anomaly detection. From each store's opening (or 2024-01-01) to the last
-- day of data. Row access: REGION_RAP on region (dbt_project.yml).
WITH last_day AS (
    SELECT MAX(ticket_date) AS last_ticket_date FROM {{ ref('fct_tickets') }}
),

store_days AS (
    SELECT
        d.date_day,
        s.store_id,
        s.store_name,
        s.city,
        s.region,
        s.store_format
    FROM {{ ref('dim_date') }} AS d
    INNER JOIN {{ ref('dim_stores') }} AS s ON d.date_day >= s.opening_date
    CROSS JOIN last_day AS l
    WHERE d.date_day BETWEEN '2024-01-01'::DATE AND l.last_ticket_date
),

sales AS (
    SELECT
        ticket_date,
        store_id,
        COUNT(*) AS ticket_count,
        COUNT_IF(is_loyalty_ticket) AS loyalty_ticket_count,
        COUNT_IF(sales_channel = 'Click and collect') AS click_and_collect_ticket_count,
        SUM(item_count) AS item_count,
        SUM(total_amount) AS sales_amount
    FROM {{ ref('fct_tickets') }}
    GROUP BY ticket_date, store_id
)

SELECT
    sd.date_day,
    sd.store_id,
    sd.store_name,
    sd.city,
    sd.region,
    sd.store_format,
    COALESCE(sa.ticket_count, 0) AS ticket_count,
    COALESCE(sa.loyalty_ticket_count, 0) AS loyalty_ticket_count,
    COALESCE(sa.click_and_collect_ticket_count, 0) AS click_and_collect_ticket_count,
    COALESCE(sa.item_count, 0) AS item_count,
    COALESCE(sa.sales_amount, 0) AS sales_amount,
    ROUND(sa.sales_amount / NULLIF(sa.ticket_count, 0), 2) AS average_basket
FROM store_days AS sd
LEFT JOIN sales AS sa ON sd.date_day = sa.ticket_date AND sd.store_id = sa.store_id
