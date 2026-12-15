-- =============================================================================
-- 05_raw_tables.sql
-- Landing stage, file format and RAW tables.
--
-- Run as: SOLENNE_PLATFORM_ADMIN. Idempotent: CREATE OR ALTER keeps the data
-- and the grants of an existing table and only applies differences (for
-- example a new column).
--
-- How data arrives (built in phase 2):
--   the generator writes one day of CSV files into
--     @solenne_raw.landing.inbound/<source>/<yyyy>/<mm>/<dd>/<file>.csv
--   a daily task runs COPY INTO the tables below. COPY keeps a 64-day load
--   history per table, so a file is never loaded twice.
--
-- Conventions:
--   - Column names in the files match the table columns (COPY ... MATCH_BY_COLUMN_NAME).
--   - Every RAW table ends with three load-metadata columns filled by COPY
--     (INCLUDE_METADATA): source file, row number in the file, load time.
--   - Values stay as the source system sends them: store names, regions,
--     product labels and reviews are in French.
--   - No primary keys or NOT NULL here: RAW accepts what arrives; dbt tests
--     (phase 3) check uniqueness and completeness downstream.
-- =============================================================================

USE ROLE solenne_platform_admin;

-- -----------------------------------------------------------------------------
-- Landing zone
-- -----------------------------------------------------------------------------
-- Internal stage (a trial account has no cloud bucket of its own). Server-side
-- encryption is required for the directory table and for presigned URLs.
CREATE OR ALTER STAGE solenne_raw.landing.inbound
    DIRECTORY = (ENABLE = TRUE)
    ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')
    COMMENT = 'Incoming files, one folder per source: pos/, master/, feedback/';

-- PARSE_HEADER reads column names from the first line, which lets COPY match
-- columns by name. ERROR_ON_COLUMN_COUNT_MISMATCH must be FALSE with it.
CREATE OR ALTER FILE FORMAT solenne_raw.landing.csv_with_header
    TYPE = CSV
    PARSE_HEADER = TRUE
    FIELD_DELIMITER = ','
    FIELD_OPTIONALLY_ENCLOSED_BY = '"'
    NULL_IF = ('')
    EMPTY_FIELD_AS_NULL = TRUE
    ERROR_ON_COLUMN_COUNT_MISMATCH = FALSE
    ENCODING = 'UTF8'
    DATE_FORMAT = 'YYYY-MM-DD'
    TIMESTAMP_FORMAT = 'YYYY-MM-DD HH24:MI:SS'
    COMPRESSION = AUTO
    COMMENT = 'UTF-8 CSV with a header line, comma-separated, double quotes around text';


-- -----------------------------------------------------------------------------
-- POS: one file of ticket headers and one of ticket lines per day
-- -----------------------------------------------------------------------------
CREATE OR ALTER TABLE solenne_raw.pos.tickets (
    ticket_id NUMBER(12, 0) COMMENT 'Ticket number, unique across stores',
    ticket_date DATE COMMENT 'Business date of the sale',
    ticket_ts TIMESTAMP_NTZ COMMENT 'Local time (Europe/Paris) at the till',
    store_id NUMBER(4, 0),
    customer_id NUMBER(10, 0) COMMENT 'Loyalty card holder; NULL when no card was scanned',
    channel VARCHAR(20) COMMENT 'Sales channel as sent by the till system',
    item_count NUMBER(6, 0) COMMENT 'Sum of quantities on the ticket',
    total_amount NUMBER(12, 2) COMMENT 'Total incl. VAT in EUR, after discounts',
    _source_file VARCHAR COMMENT 'Load metadata: stage path of the file',
    _source_row NUMBER COMMENT 'Load metadata: row number in the file',
    _loaded_at TIMESTAMP_LTZ COMMENT 'Load metadata: time of the COPY'
)
COMMENT = 'Till tickets (headers), as received. Append-only.';

CREATE OR ALTER TABLE solenne_raw.pos.ticket_lines (
    ticket_id NUMBER(12, 0),
    line_number NUMBER(4, 0) COMMENT 'Position on the ticket, from 1',
    product_id NUMBER(6, 0),
    quantity NUMBER(6, 0),
    unit_price NUMBER(10, 2) COMMENT 'Catalogue price incl. VAT at the time of sale, EUR',
    discount_rate NUMBER(3, 2) COMMENT '0, 0.10, 0.20 or 0.30',
    line_amount NUMBER(12, 2) COMMENT 'quantity * unit_price * (1 - discount_rate), EUR',
    _source_file VARCHAR,
    _source_row NUMBER,
    _loaded_at TIMESTAMP_LTZ
)
COMMENT = 'Till ticket lines, one product per line, as received. Append-only.';


-- -----------------------------------------------------------------------------
-- MASTER: stores and products arrive as a full daily snapshot, customers as
-- a daily delta (new and changed loyalty accounts). dbt keeps the latest
-- version of each key.
-- -----------------------------------------------------------------------------
CREATE OR ALTER TABLE solenne_raw.master.stores (
    store_id NUMBER(4, 0),
    store_name VARCHAR(100),
    city VARCHAR(60),
    region VARCHAR(60) COMMENT 'French administrative region, e.g. Auvergne-Rhône-Alpes',
    store_format VARCHAR(10) COMMENT 'Hyper, Super or Proxi',
    surface_m2 NUMBER(6, 0),
    opening_date DATE,
    latitude FLOAT,
    longitude FLOAT,
    _source_file VARCHAR,
    _source_row NUMBER,
    _loaded_at TIMESTAMP_LTZ
)
COMMENT = 'Store master data, full snapshot every day. Append-only.';

CREATE OR ALTER TABLE solenne_raw.master.products (
    product_id NUMBER(6, 0),
    product_name VARCHAR(200),
    category VARCHAR(60),
    subcategory VARCHAR(60),
    brand VARCHAR(60),
    is_private_label BOOLEAN COMMENT 'TRUE for the chain''s own brand (about 30 % cheaper)',
    unit_price NUMBER(10, 2) COMMENT 'Current shelf price incl. VAT, EUR',
    _source_file VARCHAR,
    _source_row NUMBER,
    _loaded_at TIMESTAMP_LTZ
)
COMMENT = 'Product catalogue, full snapshot every day. Append-only.';

CREATE OR ALTER TABLE solenne_raw.master.customers (
    customer_id NUMBER(10, 0) COMMENT 'Loyalty account number (pseudonymous: no names, no contact details)',
    salutation VARCHAR(10) COMMENT 'Mme or M.',
    birth_date DATE COMMENT 'Personal data: masked downstream',
    signup_date DATE,
    signup_channel VARCHAR(20) COMMENT 'Store, app or website, as sent by the CRM',
    email_opt_in BOOLEAN,
    sms_opt_in BOOLEAN,
    home_latitude FLOAT COMMENT 'Personal data: rounded home location; NULL if the address could not be geocoded',
    home_longitude FLOAT COMMENT 'Personal data: see home_latitude',
    _source_file VARCHAR,
    _source_row NUMBER,
    _loaded_at TIMESTAMP_LTZ
)
COMMENT = 'Loyalty customers, daily delta (new and changed accounts). Append-only.';


-- -----------------------------------------------------------------------------
-- FEEDBACK
-- -----------------------------------------------------------------------------
CREATE OR ALTER TABLE solenne_raw.feedback.reviews (
    review_id NUMBER(10, 0),
    ticket_id NUMBER(12, 0) COMMENT 'Ticket the review refers to',
    customer_id NUMBER(10, 0),
    store_id NUMBER(4, 0),
    review_date DATE,
    rating NUMBER(1, 0) COMMENT '1 (worst) to 5 (best)',
    review_text VARCHAR(2000) COMMENT 'Free text, in French',
    _source_file VARCHAR,
    _source_row NUMBER,
    _loaded_at TIMESTAMP_LTZ
)
COMMENT = 'Customer reviews left after a visit, daily file. Append-only.';
