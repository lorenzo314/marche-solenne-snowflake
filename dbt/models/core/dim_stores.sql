-- Stores, one row per store (latest master data).
SELECT
    store_id,
    store_name,
    city,
    region,
    store_format,
    surface_m2,
    opening_date,
    latitude,
    longitude
FROM {{ ref('stg_master__stores') }}
