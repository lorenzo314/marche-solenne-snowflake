-- Loyalty customers, one row per account.
--
-- Personal data: birth_date and the home coordinates are tagged PII by the
-- post-hook, so they are masked for every role not cleared for them.
-- Incremental on purpose: the table is merged into, never replaced, so the
-- tags stay on between builds. Only the first build (or a full refresh)
-- creates the table, and the post-hook tags it in the same dbt run.
{{
    config(
        materialized='incremental',
        unique_key='customer_id',
        incremental_strategy='merge',
        post_hook="{{ set_pii_tags({
            'birth_date': 'birth_date',
            'home_latitude': 'home_location',
            'home_longitude': 'home_location'
        }) }}"
    )
}}

SELECT
    customer_id,
    salutation,
    birth_date,
    signup_date,
    signup_channel,
    email_opt_in,
    sms_opt_in,
    home_latitude,
    home_longitude,
    home_latitude IS NOT NULL AND home_longitude IS NOT NULL AS has_home_location,
    loaded_at
FROM {{ ref('stg_master__customers') }}
{% if is_incremental() %}
WHERE loaded_at > (SELECT MAX(loaded_at) FROM {{ this }})
{% endif %}
