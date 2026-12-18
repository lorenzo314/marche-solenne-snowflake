-- Products: the latest version of each product across all snapshot files
-- (see stg_master__stores for why the file path gives the order), with
-- English category and sub-category labels.
WITH products AS (
    SELECT * FROM {{ source('master', 'products') }}
),

category_labels AS (
    SELECT * FROM {{ ref('product_category_labels') }}
)

SELECT
    p.product_id,
    p.product_name,
    p.category AS category_source,
    p.subcategory AS subcategory_source,
    cl.category,
    cl.subcategory,
    p.brand,
    p.is_private_label,
    p.unit_price AS current_unit_price,
    p._source_file AS source_file,
    p._loaded_at AS loaded_at
FROM products AS p
LEFT JOIN category_labels AS cl
    ON p.category = cl.category_source AND p.subcategory = cl.subcategory_source
QUALIFY ROW_NUMBER() OVER (PARTITION BY p.product_id ORDER BY p._source_file DESC, p._source_row DESC) = 1
