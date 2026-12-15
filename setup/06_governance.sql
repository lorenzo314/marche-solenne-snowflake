-- =============================================================================
-- 06_governance.sql
-- Masking (personal data) and row access (regions) policies, defined once in
-- SOLENNE_ADMIN.GOVERNANCE.
--
-- Run as: SOLENNE_PLATFORM_ADMIN. Idempotent: CREATE OR ALTER changes a
-- policy body in place, even while it is attached to columns.
--
-- The policies are created here but attached in phase 3 and 4, when dbt
-- builds the tables they protect:
--   - PII masking is TAG-BASED: dbt tags customer columns with
--     SOLENNE_ADMIN.GOVERNANCE.PII and the tag carries the masking policies.
--     A new personal column is protected as soon as it is tagged.
--   - REGION_RAP is added to the marts that have a REGION column.
--
-- Who sees what:
--   personal data   clear for TRANSFORMER (builds models) and DATA_SCIENTIST
--                   (nearest-store analysis); generalised for everyone else
--                   (birth date -> 1 January of the birth year,
--                   home location -> rounded to 0.1 degree, about 10 km).
--   regions         all rows for ANALYST, DATA_SCIENTIST, TRANSFORMER;
--                   for anyone else, only the regions mapped to their user
--                   in USER_REGION_MAP.
--
-- IS_ROLE_IN_SESSION follows the role hierarchy (the platform admin inherits
-- every functional role) and also sees SECONDARY roles: demo users are created
-- with DEFAULT_SECONDARY_ROLES = () so tests reflect their one role only.
-- =============================================================================

USE ROLE solenne_platform_admin;

-- -----------------------------------------------------------------------------
-- Personal data: tag + masking policies (one per data type)
-- -----------------------------------------------------------------------------
CREATE OR ALTER TAG solenne_admin.governance.pii
    ALLOWED_VALUES 'birth_date', 'home_location'
    COMMENT = 'Personal data. Columns with this tag are masked by type-specific policies.';

CREATE OR ALTER MASKING POLICY solenne_admin.governance.pii_date_mask
AS (val DATE) RETURNS DATE ->
    CASE
        WHEN IS_ROLE_IN_SESSION('SOLENNE_TRANSFORMER') THEN val
        WHEN IS_ROLE_IN_SESSION('SOLENNE_DATA_SCIENTIST') THEN val
        ELSE DATE_TRUNC('YEAR', val)
    END
COMMENT = 'PII dates (birth date): year only, unless the role needs the exact value';

CREATE OR ALTER MASKING POLICY solenne_admin.governance.pii_float_mask
AS (val FLOAT) RETURNS FLOAT ->
    CASE
        WHEN IS_ROLE_IN_SESSION('SOLENNE_TRANSFORMER') THEN val
        WHEN IS_ROLE_IN_SESSION('SOLENNE_DATA_SCIENTIST') THEN val
        ELSE ROUND(val, 1)
    END
COMMENT = 'PII coordinates: rounded to 0.1 degree (about 10 km), unless the role needs the exact value';

CREATE OR ALTER MASKING POLICY solenne_admin.governance.pii_string_mask
AS (val VARCHAR) RETURNS VARCHAR ->
    CASE
        WHEN IS_ROLE_IN_SESSION('SOLENNE_TRANSFORMER') THEN val
        WHEN IS_ROLE_IN_SESSION('SOLENNE_DATA_SCIENTIST') THEN val
        ELSE '***'
    END
COMMENT = 'PII text: hidden, unless the role needs the value. No text column is tagged yet.';

-- One tag, one policy per data type: a tagged column gets the policy that
-- matches its type. FORCE replaces a policy already set for the same type, so
-- the statement can be re-run.
ALTER TAG solenne_admin.governance.pii SET
    MASKING POLICY solenne_admin.governance.pii_date_mask,
    MASKING POLICY solenne_admin.governance.pii_float_mask,
    MASKING POLICY solenne_admin.governance.pii_string_mask
    FORCE;


-- -----------------------------------------------------------------------------
-- Regions: mapping table + row access policy
-- -----------------------------------------------------------------------------
-- One row per (user, region). A user may manage several regions.
-- Region names must match SOLENNE_RAW.MASTER.STORES.REGION exactly (French).
CREATE OR ALTER TABLE solenne_admin.governance.user_region_map (
    user_name VARCHAR(255) NOT NULL COMMENT 'Snowflake user name, as returned by CURRENT_USER()',
    region VARCHAR(60) NOT NULL COMMENT 'Region the user may see',
    updated_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP()
)
COMMENT = 'Which regions each regional manager may see. Read by REGION_RAP.';

-- The two demo regional managers (users created in 07_users.sql).
MERGE INTO solenne_admin.governance.user_region_map AS t
USING (
    SELECT
        column1 AS user_name,
        column2 AS region
    FROM VALUES
        ('DEMO_MANAGER_LYON', 'Auvergne-Rhône-Alpes'),
        ('DEMO_MANAGER_PACA', 'Provence-Alpes-Côte d''Azur')
) AS s
    ON t.user_name = s.user_name AND t.region = s.region
WHEN NOT MATCHED THEN
    INSERT (user_name, region) VALUES (s.user_name, s.region);

-- The mapping table is read inside the policy with the policy owner's rights:
-- querying roles need no grant on it.
-- The argument is called row_region, not region: inside the subquery an
-- unqualified "region" would resolve to m.region and the test would always
-- be true.
CREATE OR ALTER ROW ACCESS POLICY solenne_admin.governance.region_rap
AS (row_region VARCHAR) RETURNS BOOLEAN ->
    IS_ROLE_IN_SESSION('SOLENNE_ANALYST')
    OR IS_ROLE_IN_SESSION('SOLENNE_DATA_SCIENTIST')
    OR IS_ROLE_IN_SESSION('SOLENNE_TRANSFORMER')
    OR EXISTS (
        SELECT 1
        FROM solenne_admin.governance.user_region_map AS m
        WHERE m.user_name = CURRENT_USER()
            AND m.region = row_region
    )
COMMENT = 'Head office sees every region; regional managers see the regions mapped to their user';


-- -----------------------------------------------------------------------------
-- Let dbt attach the governance objects to the tables it builds (phase 3):
-- it tags customer columns with PII and adds REGION_RAP to the marts.
-- -----------------------------------------------------------------------------
GRANT USAGE ON DATABASE solenne_admin TO ROLE solenne_transformer;
GRANT USAGE ON SCHEMA solenne_admin.governance TO ROLE solenne_transformer;
GRANT APPLY ON TAG solenne_admin.governance.pii TO ROLE solenne_transformer;
GRANT APPLY ON ROW ACCESS POLICY solenne_admin.governance.region_rap TO ROLE solenne_transformer;
