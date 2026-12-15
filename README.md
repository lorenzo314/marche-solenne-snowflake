# Marché Solenne – a Snowflake data platform

A complete, runnable Snowflake data platform for a fictional French grocery chain: daily data loads, dbt transformations, a Streamlit dashboard, role-based security and monitoring. Clone it, run one script on a free Snowflake trial account, then sign in as different demo users to see different data and permissions.

> **Marché Solenne is a fictional company; all data is synthetic.**

> 🚧 **Work in progress.** Phase 1 (core platform: roles, warehouses, databases, grants, RAW tables, policies, users) is written. Data, dbt, dashboard and operations follow. See [CHANGELOG.md](CHANGELOG.md).

## Architecture

```
generator (Python stored procedure)
  └─ writes yesterday's files ─► internal stage @SOLENNE_RAW.LANDING.INBOUND
                                   └─ daily task: COPY INTO RAW tables (load history = no duplicates)
dbt (task, after the load)
  RAW ──► STAGING (views) ──► CORE (incremental facts, dimensions) ──► MARTS (reporting tables)
consumers
  Streamlit sales dashboard (row access by region) · ML forecast and anomaly detection (optional)
operations
  alerts (no load today, failed task) · resource monitor · cost and usage views
```

| Database | Schemas | Content |
|---|---|---|
| `SOLENNE_RAW` | `LANDING`, `POS`, `MASTER`, `FEEDBACK` | Data as received, append-only |
| `SOLENNE_ANALYTICS` | `STAGING`, `CORE`, `MARTS` | Built by dbt only |
| `SOLENNE_APPS` | `DASHBOARDS`, `ML` | Streamlit apps, ML models and outputs |
| `SOLENNE_ADMIN` | `GOVERNANCE`, `MONITORING`, `OPS` | Policies, alerts, tasks |

## Quick start

**You need:** a Snowflake account where you have `ACCOUNTADMIN` (a [free trial](https://signup.snowflake.com/) works: Enterprise edition, any cloud and region), the [Snowflake CLI](https://docs.snowflake.com/en/developer-guide/snowflake-cli/installation/installation) (`snow`), `openssl` and `bash`.

```bash
git clone <this repository> && cd <repository folder>

# 1. Tell the Snowflake CLI how to reach your account (once).
snow connection add            # name it e.g. "solenne"; user with ACCOUNTADMIN

# 2. Install. You are asked for a password for the demo users.
scripts/install.sh -c solenne

# 3. Check: the last table shows PASS on every line.
snow sql -c solenne -f tests/sql/phase1_checks.sql
```

Then sign in to Snowsight with one of the demo users:

| User | Role | Sees |
|---|---|---|
| `DEMO_ANALYST` | `SOLENNE_ANALYST` | All regions, customer personal data generalised |
| `DEMO_MANAGER_LYON` | `SOLENNE_REGION_MANAGER` | Auvergne-Rhône-Alpes only |
| `DEMO_MANAGER_PACA` | `SOLENNE_REGION_MANAGER` | Provence-Alpes-Côte d'Azur only |
| `DEMO_DATA_SCIENTIST` | `SOLENNE_DATA_SCIENTIST` | All regions, clear personal data, ML schema |

Details: [docs/roles.md](docs/roles.md).

## Teardown

```bash
scripts/teardown.sh -c solenne
```

This removes every object the repository created: users, databases, warehouses, resource monitor and roles. The repository changes no account parameter.

## Design choices

- **Plain, idempotent SQL run by the Snowflake CLI.** Every setup file can be run again: `CREATE OR ALTER` for databases, schemas, roles, tables and policies; `IF NOT EXISTS` + `ALTER` for warehouses and the resource monitor. The next step for a real team would be Terraform or Snowflake DCM Projects.
- **Functional roles on top of database roles.** Users get one functional role; access is granted per schema through database roles, defined in one file. See [docs/roles.md](docs/roles.md).
- **Managed access schemas.** Object owners (dbt, the loader) cannot grant access; only the platform admin can.
- **One environment.** Database names are fixed (`SOLENNE_*`). A DEV/PROD split would prefix them.
- **Runs on a trial account.** Internal stage only (no cloud bucket), so files are loaded by a scheduled task, not Snowpipe auto-ingest. Cortex AI features are optional, because a trial account needs a payment card for them.
- **Cost guardrails.** XSMALL warehouses with 60-second auto-suspend, statement timeouts, and one monthly resource monitor (20 credits).

## Repository layout

```
setup/           numbered, idempotent SQL, run in order by scripts/install.sh
scripts/         install.sh, teardown.sh
tests/sql/       checks run after installation
docs/            roles and access model
```

## License

[MIT](LICENSE)
