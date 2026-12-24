# Roles and access

The platform uses two layers of roles, as Snowflake recommends:

- **Functional roles** (account roles) describe *who* someone is: a loader, an analyst, a regional manager. Users get functional roles only.
- **Access roles** (database roles) describe *what* can be done on one schema: read (`_R`) or read-write (`_RW`). Functional roles get access roles.

Access roles are database roles, so they live inside their database and are dropped with it. The account keeps only the eight functional roles.

## Functional roles

```mermaid
graph BT
    LOADER[SOLENNE_LOADER] --> PA[SOLENNE_PLATFORM_ADMIN]
    TRANSFORMER[SOLENNE_TRANSFORMER] --> PA
    ANALYST[SOLENNE_ANALYST] --> PA
    RM[SOLENNE_REGION_MANAGER] --> PA
    DS[SOLENNE_DATA_SCIENTIST] --> PA
    DO[SOLENNE_DASHBOARD_OWNER] --> PA
    MON[SOLENNE_MONITOR] --> PA
    PA --> SYSADMIN
    SYSADMIN --> ACCOUNTADMIN
```

| Functional role | Used by | Can do |
|---|---|---|
| `SOLENNE_PLATFORM_ADMIN` | Data platform team, installer | Owns databases, schemas, warehouses, policies. Inherits every other functional role. |
| `SOLENNE_LOADER` | `SVC_LOADER`, ingestion tasks | Writes files to the landing stage, appends to `SOLENNE_RAW` tables (cannot update or delete). Owns the ingestion procedures and tasks in `SOLENNE_ADMIN.OPS`. |
| `SOLENNE_TRANSFORMER` | `SVC_DBT`, dbt task | Reads `SOLENNE_RAW`, builds and owns every model in `SOLENNE_ANALYTICS`, tags PII columns, attaches the region policy. Owns the dbt project object `SOLENNE_ADMIN.OPS.SOLENNE_DBT` and its tasks. |
| `SOLENNE_ANALYST` | `DEMO_ANALYST` | Reads `CORE` and `MARTS`, all regions. Customer birth dates and home locations are generalised. |
| `SOLENNE_REGION_MANAGER` | `DEMO_MANAGER_LYON`, `DEMO_MANAGER_PACA` | Sales dashboard and `MARTS`, only for the regions mapped to the user. |
| `SOLENNE_DATA_SCIENTIST` | `DEMO_DATA_SCIENTIST` | Reads `CORE` and `MARTS` with clear personal data, trains models and runs the Cortex AI script (`extras/`) in `SOLENNE_APPS.ML`. |
| `SOLENNE_DASHBOARD_OWNER` | Dashboard deployment | Owns the Streamlit apps in `SOLENNE_APPS.DASHBOARDS`. Reads no data itself: the app queries the marts with the viewer's privileges (restricted caller's rights, `setup/12_dashboard.sql`). |
| `SOLENNE_MONITOR` | Alerts | Owns the alerts, the alert log and the cost and usage views in `SOLENNE_ADMIN.MONITORING`. Reads the pipeline run logs in `OPS` and the account's usage history (`SNOWFLAKE.USAGE_VIEWER`); no access to `RAW` or `ANALYTICS`. |

Roles are created and owned by `USERADMIN`. Objects are created and owned by `SOLENNE_PLATFORM_ADMIN`, except the dbt project, its models and tasks, which `SOLENNE_TRANSFORMER` owns, the ingestion procedures, tasks and load log, which `SOLENNE_LOADER` owns, and the alerts and cost views, which `SOLENNE_MONITOR` owns. A task or an alert runs with its owner's privileges, so each automated job gets only what it needs. Account privileges: `CREATE DATABASE`, `CREATE WAREHOUSE` and the `APPLY` privileges for masking policies, row access policies and tags for the platform admin, plus `CREATE COMPUTE POOL` and `MANAGE CALLER GRANTS` for the dashboard; `EXECUTE TASK` for the loader and the transformer; `EXECUTE ALERT` and `EXECUTE MANAGED ALERT` (serverless alerts) for the monitor, which also gets the `SNOWFLAKE` database roles `USAGE_VIEWER` (usage history in `ACCOUNT_USAGE`) and `ALERT_VIEWER` (alert schedule functions) instead of `IMPORTED PRIVILEGES` on the whole `SNOWFLAKE` database.

## Access roles

| Database | Access roles | Privileges |
|---|---|---|
| `SOLENNE_RAW` | `AR_LANDING_R` / `_RW` | Stage READ, file format USAGE / + stage WRITE |
| | `AR_POS_R` / `_RW`, `AR_MASTER_R` / `_RW`, `AR_FEEDBACK_R` / `_RW` | SELECT / + INSERT (append only) |
| `SOLENNE_ANALYTICS` | `AR_STAGING_R` / `_RW`, `AR_CORE_R` / `_RW`, `AR_MARTS_R` / `_RW` | SELECT / + CREATE TABLE, CREATE VIEW |
| `SOLENNE_APPS` | `AR_DASHBOARDS_R` / `_RW` | USAGE on Streamlit apps / + CREATE STREAMLIT, CREATE STAGE |
| | `AR_ML_R` / `_RW` | SELECT / + CREATE TABLE, VIEW, ML forecast and anomaly detection models |
| `SOLENNE_ADMIN` | `AR_OPS_R` / `_RW` | SELECT on the run logs in `OPS` / + CREATE PROCEDURE, TASK, TABLE, STREAM, DBT PROJECT in `OPS`, READ on the code stage |
| | `AR_MONITORING_R` / `_RW` | SELECT on the alert log and views in `MONITORING` / + CREATE ALERT, TABLE, VIEW |

Each `_RW` role includes its `_R` role. Every privilege is granted on existing objects (`ALL`) and on objects created later (`FUTURE`); for Streamlit apps on future ones only, since the first app is deployed after the grants.

| Functional role | RAW | ANALYTICS | APPS |
|---|---|---|---|
| LOADER | LANDING_RW, POS_RW, MASTER_RW, FEEDBACK_RW | | (ADMIN: OPS_RW) |
| TRANSFORMER | POS_R, MASTER_R, FEEDBACK_R | STAGING_RW, CORE_RW, MARTS_RW | (ADMIN: OPS_RW) |
| ANALYST | | CORE_R, MARTS_R | DASHBOARDS_R |
| REGION_MANAGER | | MARTS_R | DASHBOARDS_R |
| DATA_SCIENTIST | | CORE_R, MARTS_R | DASHBOARDS_R, ML_RW |
| DASHBOARD_OWNER | | | DASHBOARDS_RW |
| MONITOR | | | (ADMIN: MONITORING_RW, OPS_R) |

## Managed access schemas

Every schema is created `WITH MANAGED ACCESS`. dbt owns the tables it builds, but only the schema owner (`SOLENNE_PLATFORM_ADMIN`) can grant access to them. Access is therefore defined in one place, `setup/04_grants.sql`, and cannot drift through grants issued by object owners.

## Policies

| Policy | Protects | Rule |
|---|---|---|
| Tag `PII` + `PII_DATE_MASK`, `PII_FLOAT_MASK`, `PII_STRING_MASK` | Customer birth date and home coordinates in `CORE.DIM_CUSTOMERS` (tagged by a dbt post-hook) | Clear for TRANSFORMER and DATA_SCIENTIST; otherwise birth date → 1 January of the birth year, coordinates rounded to 0.1° (≈ 10 km) |
| `REGION_RAP` | Every mart (each has a `REGION` column); dbt puts it in the `CREATE TABLE` statement, so a rebuilt mart is never unprotected | All rows for ANALYST, DATA_SCIENTIST, TRANSFORMER; otherwise only regions mapped to `CURRENT_USER()` in `GOVERNANCE.USER_REGION_MAP` |

## Testing a role

Snowflake activates all of a user's roles as *secondary roles* by default, which can make a role test pass for the wrong reason. Demo users are created with `DEFAULT_SECONDARY_ROLES = ()`. When testing as the installer, switch in this order:

```sql
USE ROLE solenne_analyst;
USE WAREHOUSE solenne_bi_wh;
USE SECONDARY ROLES NONE;   -- last
```
