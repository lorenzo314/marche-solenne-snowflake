-- Stores: the latest version of each store across all snapshot files.
-- Files are named <source>/<yyyy>/<prefix>_<yyyy-mm[-dd]>.csv.gz, so the
-- file path sorts in date order: the last file is the latest snapshot.
WITH stores AS (
    SELECT * FROM {{ source('master', 'stores') }}
),

format_labels AS (
    SELECT
        source_value,
        label
    FROM {{ ref('value_labels') }}
    WHERE domain = 'store_format'
)

SELECT
    s.store_id,
    s.store_name,
    s.city,
    s.region,
    s.store_format AS store_format_source,
    fl.label AS store_format,
    s.surface_m2,
    s.opening_date,
    s.latitude,
    s.longitude,
    s._source_file AS source_file,
    s._loaded_at AS loaded_at
FROM stores AS s
LEFT JOIN format_labels AS fl ON s.store_format = fl.source_value
QUALIFY ROW_NUMBER() OVER (PARTITION BY s.store_id ORDER BY s._source_file DESC, s._source_row DESC) = 1
