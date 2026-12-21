-- =============================================================================
-- tests/sql/phase1_checks.sql
-- Checks that setup/00-07 produced the expected platform.
--
-- Run as: the installer (ACCOUNTADMIN), after scripts/install.sh:
--   snow sql -c <connection> -f tests/sql/phase1_checks.sql
-- Changes: nothing (SHOW and SELECT only). Resumes SOLENNE_BI_WH and the
-- role warehouses for a few seconds.
--
-- Output: the LAST result is a table with one line per check and a
-- PASS/FAIL column. Everything before it is intermediate output.
--
-- Pattern: SHOW ... ; SET qid = LAST_QUERY_ID(); SET cNN = (SELECT ... FROM
-- TABLE(RESULT_SCAN($qid))). Session variables survive USE ROLE, so the
-- role-visibility checks can be collected in the same final table.
-- =============================================================================

USE ROLE accountadmin;
USE WAREHOUSE solenne_bi_wh;

-- --- Roles ---------------------------------------------------------------------
SHOW ROLES LIKE 'SOLENNE%';
SET qid = LAST_QUERY_ID();
SET c01 = (SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid)));

SHOW GRANTS TO ROLE solenne_platform_admin;
SET qid = LAST_QUERY_ID();
SET c02 = (
    SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid))
    WHERE "privilege" = 'USAGE' AND "granted_on" = 'ROLE' AND "name" LIKE 'SOLENNE%'
);

SHOW GRANTS OF ROLE solenne_platform_admin;
SET qid = LAST_QUERY_ID();
SET c03 = (
    SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid))
    WHERE "granted_to" = 'ROLE' AND "grantee_name" = 'SYSADMIN'
);

-- --- Warehouses ----------------------------------------------------------------
SHOW WAREHOUSES LIKE 'SOLENNE%';
SET qid = LAST_QUERY_ID();
SET c04 = (
    SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid))
    WHERE "owner" = 'SOLENNE_PLATFORM_ADMIN'
        AND UPPER(REPLACE("size", '-', '')) = 'XSMALL'
        AND "auto_suspend"::NUMBER = 60
        AND "resource_monitor" = 'SOLENNE_MONTHLY_RM'
);

-- --- Databases and schemas -----------------------------------------------------
SHOW DATABASES LIKE 'SOLENNE%';
SET qid = LAST_QUERY_ID();
SET c05 = (
    SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid))
    WHERE "owner" = 'SOLENNE_PLATFORM_ADMIN'
);

SET c06 = (
    SELECT COUNT(*) FROM (
        SELECT
            schema_name,
            is_managed_access
        FROM solenne_raw.information_schema.schemata
        UNION ALL
        SELECT
            schema_name,
            is_managed_access
        FROM solenne_analytics.information_schema.schemata
        UNION ALL
        SELECT
            schema_name,
            is_managed_access
        FROM solenne_apps.information_schema.schemata
        UNION ALL
        SELECT
            schema_name,
            is_managed_access
        FROM solenne_admin.information_schema.schemata
    )
    WHERE schema_name <> 'INFORMATION_SCHEMA' AND is_managed_access = 'YES'
);

SET c07 = (
    SELECT COUNT(*) FROM (
        SELECT schema_name FROM solenne_raw.information_schema.schemata
        UNION ALL
        SELECT schema_name FROM solenne_analytics.information_schema.schemata
        UNION ALL
        SELECT schema_name FROM solenne_apps.information_schema.schemata
        UNION ALL
        SELECT schema_name FROM solenne_admin.information_schema.schemata
    )
    WHERE schema_name = 'PUBLIC'
);

-- --- RAW objects ---------------------------------------------------------------
SET c08 = (
    SELECT COUNT(*) FROM solenne_raw.information_schema.tables
    WHERE table_schema <> 'INFORMATION_SCHEMA' AND table_type = 'BASE TABLE'
);

-- --- Access roles (database roles) ---------------------------------------------
SHOW DATABASE ROLES IN DATABASE solenne_raw;
SET qid = LAST_QUERY_ID();
SET c09a = (SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid)) WHERE STARTSWITH("name", 'AR_'));

SHOW DATABASE ROLES IN DATABASE solenne_analytics;
SET qid = LAST_QUERY_ID();
SET c09b = (SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid)) WHERE STARTSWITH("name", 'AR_'));

SHOW DATABASE ROLES IN DATABASE solenne_apps;
SET qid = LAST_QUERY_ID();
SET c09c = (SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid)) WHERE STARTSWITH("name", 'AR_'));

SHOW DATABASE ROLES IN DATABASE solenne_admin;
SET qid = LAST_QUERY_ID();
SET c09d = (SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid)) WHERE STARTSWITH("name", 'AR_'));

-- Future grants in RAW.POS: SELECT on tables, SELECT on views, INSERT on tables.
SHOW FUTURE GRANTS IN SCHEMA solenne_raw.pos;
SET qid = LAST_QUERY_ID();
SET c10 = (SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid)));

-- --- Governance ----------------------------------------------------------------
SHOW MASKING POLICIES IN SCHEMA solenne_admin.governance;
SET qid = LAST_QUERY_ID();
SET c11 = (SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid)));

SHOW ROW ACCESS POLICIES IN SCHEMA solenne_admin.governance;
SET qid = LAST_QUERY_ID();
SET c12 = (SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid)));

SET c13 = (SELECT COUNT(*) FROM solenne_admin.governance.user_region_map);

-- --- Users ---------------------------------------------------------------------
SHOW USERS;
SET qid = LAST_QUERY_ID();
SET c14 = (
    SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid))
    WHERE ("name", "default_role") IN (
        ('DEMO_ANALYST', 'SOLENNE_ANALYST'),
        ('DEMO_MANAGER_LYON', 'SOLENNE_REGION_MANAGER'),
        ('DEMO_MANAGER_PACA', 'SOLENNE_REGION_MANAGER'),
        ('DEMO_DATA_SCIENTIST', 'SOLENNE_DATA_SCIENTIST'),
        ('SVC_LOADER', 'SOLENNE_LOADER'),
        ('SVC_DBT', 'SOLENNE_TRANSFORMER')
    )
);
SET c15 = (
    SELECT COUNT(*) FROM TABLE(RESULT_SCAN($qid))
    WHERE "name" IN ('SVC_LOADER', 'SVC_DBT')
        AND "type" = 'SERVICE'
        AND "has_rsa_public_key"::BOOLEAN
);

-- --- What each functional role can see -----------------------------------------
-- Order matters: USE ROLE, USE WAREHOUSE, then USE SECONDARY ROLES NONE last,
-- otherwise the installer's other roles leak into the test.
USE ROLE solenne_loader;
USE WAREHOUSE solenne_load_wh;
USE SECONDARY ROLES NONE;
SHOW DATABASES LIKE 'SOLENNE%';
SET qid = LAST_QUERY_ID();
SET c16 = (SELECT LISTAGG("name", ',') WITHIN GROUP (ORDER BY "name") FROM TABLE(RESULT_SCAN($qid)));

USE ROLE solenne_transformer;
USE WAREHOUSE solenne_transform_wh;
USE SECONDARY ROLES NONE;
SHOW DATABASES LIKE 'SOLENNE%';
SET qid = LAST_QUERY_ID();
SET c17 = (SELECT LISTAGG("name", ',') WITHIN GROUP (ORDER BY "name") FROM TABLE(RESULT_SCAN($qid)));

USE ROLE solenne_analyst;
USE WAREHOUSE solenne_bi_wh;
USE SECONDARY ROLES NONE;
SHOW DATABASES LIKE 'SOLENNE%';
SET qid = LAST_QUERY_ID();
SET c18 = (SELECT LISTAGG("name", ',') WITHIN GROUP (ORDER BY "name") FROM TABLE(RESULT_SCAN($qid)));

USE ROLE solenne_region_manager;
USE WAREHOUSE solenne_bi_wh;
USE SECONDARY ROLES NONE;
SHOW DATABASES LIKE 'SOLENNE%';
SET qid = LAST_QUERY_ID();
SET c19 = (SELECT LISTAGG("name", ',') WITHIN GROUP (ORDER BY "name") FROM TABLE(RESULT_SCAN($qid)));

USE ROLE solenne_data_scientist;
USE WAREHOUSE solenne_ds_wh;
USE SECONDARY ROLES NONE;
SHOW DATABASES LIKE 'SOLENNE%';
SET qid = LAST_QUERY_ID();
SET c20 = (SELECT LISTAGG("name", ',') WITHIN GROUP (ORDER BY "name") FROM TABLE(RESULT_SCAN($qid)));

-- The monitor role has no warehouse (its alerts are serverless), and
-- RESULT_SCAN needs one: read its SHOW output back as ACCOUNTADMIN.
USE ROLE solenne_monitor;
USE SECONDARY ROLES NONE;
SHOW DATABASES LIKE 'SOLENNE%';
SET qid = LAST_QUERY_ID();
USE ROLE accountadmin;
USE WAREHOUSE solenne_bi_wh;
SET c21 = (SELECT LISTAGG("name", ',') WITHIN GROUP (ORDER BY "name") FROM TABLE(RESULT_SCAN($qid)));

-- --- Result --------------------------------------------------------------------
USE ROLE accountadmin;
USE WAREHOUSE solenne_bi_wh;
USE SECONDARY ROLES ALL;

SELECT
    check_name,
    expected,
    actual,
    IFF(expected = actual, 'PASS', 'FAIL') AS outcome
FROM (
    SELECT column1 AS check_name, column2::VARCHAR AS expected, column3::VARCHAR AS actual
    FROM VALUES
        ('C01 functional roles exist', '8', $c01::VARCHAR),
        ('C02 platform admin inherits the 7 other roles', '7', $c02::VARCHAR),
        ('C03 platform admin granted to SYSADMIN', '1', $c03::VARCHAR),
        ('C04 warehouses: owner, XSMALL, 60 s, resource monitor', '4', $c04::VARCHAR),
        ('C05 databases owned by platform admin', '4', $c05::VARCHAR),
        ('C06 schemas with managed access', '12', $c06::VARCHAR),
        ('C07 PUBLIC schemas left', '0', $c07::VARCHAR),
        ('C08 RAW tables', '6', $c08::VARCHAR),
        (
            'C09 access roles RAW / ANALYTICS / APPS / ADMIN',
            '8/6/4/4',
            $c09a || '/' || $c09b || '/' || $c09c || '/' || $c09d
        ),
        ('C10 future grants in RAW.POS', '3', $c10::VARCHAR),
        ('C11 masking policies', '3', $c11::VARCHAR),
        ('C12 row access policies', '1', $c12::VARCHAR),
        ('C13 user-to-region mappings', '2', $c13::VARCHAR),
        ('C14 users with their default role', '6', $c14::VARCHAR),
        ('C15 service users with a public key', '2', $c15::VARCHAR),
        ('C16 LOADER sees', 'SOLENNE_ADMIN,SOLENNE_RAW', COALESCE($c16, '')),
        ('C17 TRANSFORMER sees', 'SOLENNE_ADMIN,SOLENNE_ANALYTICS,SOLENNE_RAW', COALESCE($c17, '')),
        ('C18 ANALYST sees', 'SOLENNE_ANALYTICS,SOLENNE_APPS', COALESCE($c18, '')),
        ('C19 REGION_MANAGER sees', 'SOLENNE_ANALYTICS,SOLENNE_APPS', COALESCE($c19, '')),
        ('C20 DATA_SCIENTIST sees', 'SOLENNE_ANALYTICS,SOLENNE_APPS', COALESCE($c20, '')),
        ('C21 MONITOR sees', 'SOLENNE_ADMIN', COALESCE($c21, ''))
)
ORDER BY check_name;
