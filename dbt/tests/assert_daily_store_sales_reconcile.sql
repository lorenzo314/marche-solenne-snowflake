-- The daily store mart adds up to the ticket fact: no sale lost or counted
-- twice by the store-day spine. Returns a row (= fails) when totals differ.
WITH mart AS (
    SELECT
        SUM(ticket_count) AS ticket_count,
        SUM(sales_amount) AS sales_amount
    FROM {{ ref('daily_store_sales') }}
),

fact AS (
    SELECT
        COUNT(*) AS ticket_count,
        SUM(total_amount) AS sales_amount
    FROM {{ ref('fct_tickets') }}
)

SELECT
    mart.ticket_count AS mart_tickets,
    fact.ticket_count AS fact_tickets,
    mart.sales_amount AS mart_sales,
    fact.sales_amount AS fact_sales
FROM mart
CROSS JOIN fact
WHERE mart.ticket_count != fact.ticket_count
    OR mart.sales_amount != fact.sales_amount
