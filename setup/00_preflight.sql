-- =============================================================================
-- 00_preflight.sql
-- Checks that the installer is in the right context before anything is created.
--
-- Run as: a user with ACCOUNTADMIN (scripts/install.sh does this for you).
-- Changes: nothing. This script only reads.
--
-- Design note: the repository deliberately does NOT change account-level
-- parameters such as TIMEZONE. Time zones are set on the users and tasks it
-- creates, so 99_teardown.sql can leave the account exactly as it found it.
-- =============================================================================

USE ROLE accountadmin;

-- Stops the installation with a clear message if the role switch did not work
-- (for example, the connection's user does not have ACCOUNTADMIN).
EXECUTE IMMEDIATE $$
DECLARE
    not_accountadmin EXCEPTION (-20001, 'Preflight failed: run the installation with a user that has the ACCOUNTADMIN role.');
BEGIN
    IF (CURRENT_ROLE() <> 'ACCOUNTADMIN') THEN
        RAISE not_accountadmin;
    END IF;
    RETURN 'Preflight OK: running as ACCOUNTADMIN.';
END;
$$;

-- For the installation log: where the platform is being installed.
SELECT
    CURRENT_ACCOUNT_NAME() AS account_name,
    CURRENT_REGION() AS region,
    CURRENT_USER() AS installer,
    CURRENT_VERSION() AS snowflake_version;
