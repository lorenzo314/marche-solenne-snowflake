-- =============================================================================
-- 07_users.sql
-- Service users (key-pair authentication) and demo users (password).
--
-- Run as: ACCOUNTADMIN, through scripts/install.sh, which fills in the
-- Snowflake CLI variables below (they are never stored in the repository):
--   <% demo_password %>       chosen by the installer, same for the 4 demo users
--   <% loader_public_key %>   public key of SVC_LOADER   (.keys/, git-ignored)
--   <% dbt_public_key %>      public key of SVC_DBT      (.keys/, git-ignored)
--
-- Idempotent: CREATE USER IF NOT EXISTS leaves an existing user (and its
-- password) alone; the ALTER statements bring roles, defaults and keys back
-- to the expected values.
--
-- Users get functional roles only, never access roles.
-- DEFAULT_SECONDARY_ROLES = () : a user acts with one role at a time, so what
-- a demo user sees is exactly what its role allows.
--
-- Note: on trial accounts a password alone is enough to sign in. On a paid
-- account, Snowflake requires MFA for human (TYPE = PERSON) users: each demo
-- user enrols at first sign-in.
-- =============================================================================

USE ROLE useradmin;

-- -----------------------------------------------------------------------------
-- Service users: no password, key pair only (TYPE = SERVICE cannot use one).
-- Inside Snowflake, tasks run with their owner role, not with these users.
-- These users are what an external tool (an orchestrator, CI running
-- `snow`/dbt) would sign in with.
-- -----------------------------------------------------------------------------
CREATE USER IF NOT EXISTS svc_loader
    TYPE = SERVICE  -- noqa: CP02
    COMMENT = 'Marché Solenne: ingestion service (key pair)';

ALTER USER svc_loader SET
    TYPE = SERVICE  -- noqa: CP02
    DEFAULT_ROLE = solenne_loader
    DEFAULT_WAREHOUSE = solenne_load_wh
    DEFAULT_SECONDARY_ROLES = ()
    TIMEZONE = 'Europe/Paris'
    RSA_PUBLIC_KEY = '<% loader_public_key %>'
    COMMENT = 'Marché Solenne: ingestion service (key pair)';

GRANT ROLE solenne_loader TO USER svc_loader;

CREATE USER IF NOT EXISTS svc_dbt
    TYPE = SERVICE  -- noqa: CP02
    COMMENT = 'Marché Solenne: dbt service (key pair)';

ALTER USER svc_dbt SET
    TYPE = SERVICE  -- noqa: CP02
    DEFAULT_ROLE = solenne_transformer
    DEFAULT_WAREHOUSE = solenne_transform_wh
    DEFAULT_SECONDARY_ROLES = ()
    TIMEZONE = 'Europe/Paris'
    RSA_PUBLIC_KEY = '<% dbt_public_key %>'
    COMMENT = 'Marché Solenne: dbt service (key pair)';

GRANT ROLE solenne_transformer TO USER svc_dbt;


-- -----------------------------------------------------------------------------
-- Demo users: sign in to Snowsight with each one to see the platform
-- through a different role.
-- -----------------------------------------------------------------------------
CREATE USER IF NOT EXISTS demo_analyst
    TYPE = PERSON  -- noqa: CP02
    PASSWORD = '<% demo_password %>'
    MUST_CHANGE_PASSWORD = FALSE;

ALTER USER demo_analyst SET
    DEFAULT_ROLE = solenne_analyst
    DEFAULT_WAREHOUSE = solenne_bi_wh
    DEFAULT_NAMESPACE = solenne_analytics.marts
    DEFAULT_SECONDARY_ROLES = ()
    TIMEZONE = 'Europe/Paris'
    COMMENT = 'Marché Solenne demo: head-office analyst (all regions, PII masked)';

GRANT ROLE solenne_analyst TO USER demo_analyst;

CREATE USER IF NOT EXISTS demo_manager_lyon
    TYPE = PERSON  -- noqa: CP02
    PASSWORD = '<% demo_password %>'
    MUST_CHANGE_PASSWORD = FALSE;

ALTER USER demo_manager_lyon SET
    DEFAULT_ROLE = solenne_region_manager
    DEFAULT_WAREHOUSE = solenne_bi_wh
    DEFAULT_NAMESPACE = solenne_analytics.marts
    DEFAULT_SECONDARY_ROLES = ()
    TIMEZONE = 'Europe/Paris'
    COMMENT = 'Marché Solenne demo: regional manager, Auvergne-Rhône-Alpes';

GRANT ROLE solenne_region_manager TO USER demo_manager_lyon;

CREATE USER IF NOT EXISTS demo_manager_paca
    TYPE = PERSON  -- noqa: CP02
    PASSWORD = '<% demo_password %>'
    MUST_CHANGE_PASSWORD = FALSE;

ALTER USER demo_manager_paca SET
    DEFAULT_ROLE = solenne_region_manager
    DEFAULT_WAREHOUSE = solenne_bi_wh
    DEFAULT_NAMESPACE = solenne_analytics.marts
    DEFAULT_SECONDARY_ROLES = ()
    TIMEZONE = 'Europe/Paris'
    COMMENT = 'Marché Solenne demo: regional manager, Provence-Alpes-Côte d''Azur';

GRANT ROLE solenne_region_manager TO USER demo_manager_paca;

CREATE USER IF NOT EXISTS demo_data_scientist
    TYPE = PERSON  -- noqa: CP02
    PASSWORD = '<% demo_password %>'
    MUST_CHANGE_PASSWORD = FALSE;

ALTER USER demo_data_scientist SET
    DEFAULT_ROLE = solenne_data_scientist
    DEFAULT_WAREHOUSE = solenne_ds_wh
    DEFAULT_NAMESPACE = solenne_apps.ml
    DEFAULT_SECONDARY_ROLES = ()
    TIMEZONE = 'Europe/Paris'
    COMMENT = 'Marché Solenne demo: data scientist';

GRANT ROLE solenne_data_scientist TO USER demo_data_scientist;
