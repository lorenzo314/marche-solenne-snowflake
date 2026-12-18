-- Loyalty customers: the latest version of each account. The CRM sends new
-- and changed accounts only, so the latest file that mentions a customer wins.
-- Birth date and home coordinates are personal data: only SOLENNE_TRANSFORMER
-- reads STAGING; they are tagged PII in CORE.
WITH customers AS (
    SELECT * FROM {{ source('master', 'customers') }}
),

labels AS (
    SELECT
        domain,
        source_value,
        label
    FROM {{ ref('value_labels') }}
    WHERE domain IN ('salutation', 'signup_channel')
)

SELECT
    c.customer_id,
    c.salutation AS salutation_source,
    sl.label AS salutation,
    c.birth_date,
    c.signup_date,
    c.signup_channel AS signup_channel_source,
    cl.label AS signup_channel,
    c.email_opt_in,
    c.sms_opt_in,
    c.home_latitude,
    c.home_longitude,
    c._source_file AS source_file,
    c._loaded_at AS loaded_at
FROM customers AS c
LEFT JOIN labels AS sl ON sl.domain = 'salutation' AND c.salutation = sl.source_value
LEFT JOIN labels AS cl ON cl.domain = 'signup_channel' AND c.signup_channel = cl.source_value
QUALIFY ROW_NUMBER() OVER (PARTITION BY c.customer_id ORDER BY c._source_file DESC, c._source_row DESC) = 1
