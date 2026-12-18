-- One row per loyalty customer with at least one purchase: recency,
-- frequency and monetary value as of the last day of data, with 1-5 scores
-- (5 = best), ready for segmentation and churn analysis.
--
-- region is the region of the customer's main store (most visits; lowest
-- store_id on a tie), so regional managers see their own customers.
-- Row access: REGION_RAP on region. No personal data: the age band is built
-- here from the exact birth date and replaces it.
WITH last_day AS (
    SELECT MAX(ticket_date) AS as_of_date FROM {{ ref('fct_tickets') }}
),

visits AS (
    SELECT
        customer_id,
        store_id,
        ticket_date,
        total_amount
    FROM {{ ref('fct_tickets') }}
    WHERE customer_id IS NOT NULL
),

main_store AS (
    SELECT
        customer_id,
        store_id
    FROM visits
    GROUP BY customer_id, store_id
    QUALIFY ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY COUNT(*) DESC, store_id) = 1
),

purchases AS (
    SELECT
        v.customer_id,
        MIN(v.ticket_date) AS first_purchase_date,
        MAX(v.ticket_date) AS last_purchase_date,
        COUNT(*) AS lifetime_ticket_count,
        SUM(v.total_amount) AS lifetime_sales_amount,
        COUNT_IF(v.ticket_date > DATEADD('day', -365, l.as_of_date)) AS ticket_count_365d,
        SUM(IFF(v.ticket_date > DATEADD('day', -365, l.as_of_date), v.total_amount, 0)) AS sales_amount_365d,
        ANY_VALUE(l.as_of_date) AS as_of_date
    FROM visits AS v
    CROSS JOIN last_day AS l
    GROUP BY v.customer_id
),

customers AS (
    SELECT
        c.customer_id,
        c.salutation,
        c.signup_date,
        c.signup_channel,
        c.email_opt_in,
        c.sms_opt_in,
        FLOOR(MONTHS_BETWEEN(p.as_of_date, c.birth_date) / 12) AS age,
        p.first_purchase_date,
        p.last_purchase_date,
        DATEDIFF('day', p.last_purchase_date, p.as_of_date) AS recency_days,
        p.lifetime_ticket_count,
        p.lifetime_sales_amount,
        p.ticket_count_365d,
        p.sales_amount_365d,
        p.as_of_date,
        s.store_id AS main_store_id,
        s.store_name AS main_store_name,
        s.region
    FROM {{ ref('dim_customers') }} AS c
    INNER JOIN purchases AS p ON c.customer_id = p.customer_id
    INNER JOIN main_store AS m ON c.customer_id = m.customer_id
    INNER JOIN {{ ref('dim_stores') }} AS s ON m.store_id = s.store_id
)

SELECT
    customer_id,
    salutation,
    CASE
        WHEN age < 25 THEN '18-24'
        WHEN age < 35 THEN '25-34'
        WHEN age < 45 THEN '35-44'
        WHEN age < 55 THEN '45-54'
        WHEN age < 65 THEN '55-64'
        ELSE '65+'
    END AS age_band,
    signup_date,
    signup_channel,
    email_opt_in,
    sms_opt_in,
    main_store_id,
    main_store_name,
    region,
    first_purchase_date,
    last_purchase_date,
    recency_days,
    lifetime_ticket_count,
    lifetime_sales_amount,
    ticket_count_365d,
    sales_amount_365d,
    6 - NTILE(5) OVER (ORDER BY recency_days, customer_id) AS recency_score,
    NTILE(5) OVER (ORDER BY ticket_count_365d, customer_id) AS frequency_score,
    NTILE(5) OVER (ORDER BY sales_amount_365d, customer_id) AS monetary_score,
    recency_days > 90 AS is_lapsed,
    as_of_date
FROM customers
