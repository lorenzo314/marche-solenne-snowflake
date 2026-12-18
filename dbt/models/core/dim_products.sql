-- Products, one row per product (latest catalogue), English categories.
-- The French source labels stay available for traceability.
SELECT
    product_id,
    product_name,
    category,
    subcategory,
    brand,
    is_private_label,
    current_unit_price,
    category_source,
    subcategory_source
FROM {{ ref('stg_master__products') }}
