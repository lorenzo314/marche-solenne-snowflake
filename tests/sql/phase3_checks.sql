-- =============================================================================
-- tests/sql/phase3_checks.sql
-- Checks the dbt layer: the project object, the models, row counts against
-- RAW, the governance attached by dbt (PII tags, region row access policy)
-- and what each role actually sees.
--
-- Run as: the installer (ACCOUNTADMIN), after scripts/install.sh:
--   snow sql -c <connection> -f tests/sql/phase3_checks.sql
-- Changes: maps the installer's own user to one region in
-- GOVERNANCE.USER_REGION_MAP for check D11, and removes the mapping at the
-- end (and at the start, in case an earlier run stopped half way).
-- Everything else is SELECT.
--
-- Output: the LAST result is a table with one line per check and a
-- PASS/FAIL column.
-- =============================================================================

USE ROLE solenne_platform_admin;
USE WAREHOUSE solenne_transform_wh;
USE SECONDARY ROLES NONE;

SET installer = CURRENT_USER();
DELETE FROM solenne_admin.governance.user_region_map
WHERE user_name = $installer;

-- --- dbt project object ------------------------------------------------------------
SHOW DBT PROJECTS IN SCHEMA solenne_admin.ops;
SET qid = LAST_QUERY_ID();
SET d01 = (
    SELECT LISTAGG("name" || ':' || "owner" || ':' || "dbt_version", ',')
    FROM TABLE(RESULT_SCAN($qid))
);

-- --- Models per schema (tables include the two seeds in STAGING) ------------------
SET d02 = (
    SELECT LISTAGG(table_schema || ' ' || table_type || ' ' || n, ', ')
        WITHIN GROUP (ORDER BY table_schema, table_type)
    FROM (
        SELECT
            table_schema,
            table_type,
            COUNT(*) AS n
        FROM solenne_analytics.information_schema.tables
        WHERE table_schema IN ('STAGING', 'CORE', 'MARTS')
        GROUP BY table_schema, table_type
    )
);

-- --- Row counts: CORE holds every RAW row exactly once ------------------------------
SET d03 = (
    SELECT (SELECT COUNT(*) FROM solenne_analytics.core.fct_tickets)
        - (SELECT COUNT(DISTINCT ticket_id) FROM solenne_raw.pos.tickets)
);
SET d04 = (
    SELECT (SELECT COUNT(*) FROM solenne_analytics.core.fct_ticket_lines)
        - (SELECT COUNT(*) FROM solenne_raw.pos.ticket_lines)
);
SET d05 = (
    SELECT (SELECT COUNT(*) FROM solenne_analytics.core.dim_customers)
        - (SELECT COUNT(DISTINCT customer_id) FROM solenne_raw.master.customers)
);

-- --- Governance attached by dbt -------------------------------------------------------
SET d06 = (
    SELECT LISTAGG(column_name || '=' || tag_value, ',') WITHIN GROUP (ORDER BY column_name)
    FROM TABLE(
        solenne_analytics.information_schema.tag_references_all_columns(
            'solenne_analytics.core.dim_customers', 'table'
        )
    )
    WHERE tag_name = 'PII'
);

SET d07 = (
    SELECT LISTAGG(ref_entity_name, ',') WITHIN GROUP (ORDER BY ref_entity_name)
    FROM TABLE(
        solenne_admin.information_schema.policy_references(
            policy_name => 'solenne_admin.governance.region_rap'
        )
    )
);

-- --- Business patterns in the marts -------------------------------------------------
SET d08 = (
    SELECT COUNT(*)
    FROM solenne_analytics.marts.daily_store_sales
    WHERE store_id = 19
        AND date_day BETWEEN '2025-06-02' AND '2025-06-22'
        AND ticket_count = 0
);

-- --- What each role sees -------------------------------------------------------------
-- ANALYST: personal data generalised (birth date -> 1 January, coordinates
-- rounded to 0.1 degree), every region.
USE ROLE solenne_analyst;
USE WAREHOUSE solenne_bi_wh;
USE SECONDARY ROLES NONE;

SET d09 = (
    SELECT COUNT_IF(birth_date != DATE_TRUNC('year', birth_date))
        + COUNT_IF(home_latitude != ROUND(home_latitude, 1))
    FROM solenne_analytics.core.dim_customers
);
SET d10 = (SELECT COUNT(DISTINCT region) FROM solenne_analytics.marts.daily_store_sales);

-- DATA_SCIENTIST: exact personal data.
USE ROLE solenne_data_scientist;
USE WAREHOUSE solenne_ds_wh;
USE SECONDARY ROLES NONE;

SET d12 = (
    SELECT IFF(COUNT_IF(birth_date != DATE_TRUNC('year', birth_date)) > 0, 'true', 'false')
    FROM solenne_analytics.core.dim_customers
);

-- REGION_MANAGER: the policy filters on CURRENT_USER(), so the installer is
-- mapped to one region for the time of the check.
USE ROLE solenne_platform_admin;
INSERT INTO solenne_admin.governance.user_region_map (user_name, region)
    VALUES ($installer, 'Auvergne-Rhône-Alpes');

USE ROLE solenne_region_manager;
USE WAREHOUSE solenne_bi_wh;
USE SECONDARY ROLES NONE;

SET d11 = (
    SELECT LISTAGG(DISTINCT region, ',')
    FROM solenne_analytics.marts.customer_rfm
);

USE ROLE solenne_platform_admin;
DELETE FROM solenne_admin.governance.user_region_map
WHERE user_name = $installer;

-- --- Result ----------------------------------------------------------------------------
USE SECONDARY ROLES ALL;

SELECT
    check_name,
    expected,
    actual,
    IFF(expected = actual, 'PASS', 'FAIL') AS outcome
FROM (
    SELECT
        column1 AS check_name,
        column2::VARCHAR AS expected,
        column3::VARCHAR AS actual
    FROM VALUES
        ('D01 dbt project: owner, dbt version', 'SOLENNE_DBT:SOLENNE_TRANSFORMER:1.11.11', $d01),
        (
            'D02 models per schema',
            'CORE BASE TABLE 7, MARTS BASE TABLE 4, STAGING BASE TABLE 2, STAGING VIEW 6',
            $d02
        ),
        ('D03 fct_tickets minus RAW tickets', '0', $d03::VARCHAR),
        ('D04 fct_ticket_lines minus RAW lines', '0', $d04::VARCHAR),
        ('D05 dim_customers minus RAW customers', '0', $d05::VARCHAR),
        (
            'D06 PII tags on dim_customers',
            'BIRTH_DATE=birth_date,HOME_LATITUDE=home_location,HOME_LONGITUDE=home_location',
            $d06
        ),
        (
            'D07 marts with REGION_RAP',
            'CUSTOMER_RFM,DAILY_STORE_SALES,MONTHLY_CATEGORY_SALES,MONTHLY_STORE_REVIEWS',
            $d07
        ),
        ('D08 Toulon days without sales, June 2025', '21', $d08::VARCHAR),
        ('D09 ANALYST: exact personal values seen', '0', $d09::VARCHAR),
        ('D10 ANALYST: regions seen', '12', $d10::VARCHAR),
        ('D11 REGION_MANAGER mapped to one region sees', 'Auvergne-Rhône-Alpes', COALESCE($d11, '')),
        ('D12 DATA_SCIENTIST: exact birth dates', 'true', $d12)
)
ORDER BY check_name;
