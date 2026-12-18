-- Sales per month, region, sub-category and brand: seasonality (toys,
-- garden), private label share, discounts. Row access: REGION_RAP on region.
SELECT
    DATE_TRUNC('month', l.ticket_date) AS month_start,
    s.region,
    p.category,
    p.subcategory,
    p.brand,
    p.is_private_label,
    COUNT(*) AS line_count,
    SUM(l.quantity) AS quantity,
    SUM(l.gross_amount) AS gross_amount,
    SUM(l.discount_amount) AS discount_amount,
    SUM(l.line_amount) AS sales_amount
FROM {{ ref('fct_ticket_lines') }} AS l
INNER JOIN {{ ref('dim_products') }} AS p ON l.product_id = p.product_id
INNER JOIN {{ ref('dim_stores') }} AS s ON l.store_id = s.store_id
GROUP BY ALL
