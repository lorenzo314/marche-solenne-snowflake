# Marché Solenne – a Snowflake data platform

A complete, runnable Snowflake data platform for a fictional French grocery chain: daily data loads, dbt transformations, a Streamlit dashboard, role-based security and monitoring. Clone it, run one script on a free Snowflake trial account, then sign in as different demo users to see different data and permissions.

> **Marché Solenne is a fictional company; all data is synthetic.**

> 🚧 **Work in progress.** Done: core platform (roles, warehouses, databases, grants, policies, users) and daily ingestion (simulated source files, history since January 2024, daily task). Next: dbt, dashboard, operations. See [CHANGELOG.md](CHANGELOG.md).

## Architecture

```
06:00 Paris, task graph owned by SOLENNE_LOADER
  DAILY_GENERATE_FILES  simulated source systems (Python procedure) write the missing
     │                  days of CSV files ─► internal stage @SOLENNE_RAW.LANDING.INBOUND
     └─ DAILY_LOAD_RAW  COPY INTO the RAW tables (load history: a file is never loaded twice)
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

**You need:** a Snowflake account where you have `ACCOUNTADMIN` (a [free trial](https://signup.snowflake.com/) works: Enterprise edition, any cloud and region), the [Snowflake CLI](https://docs.snowflake.com/en/developer-guide/snowflake-cli/installation/installation) (`snow`, version 3.13 or later), `openssl` and `bash`.

```bash
git clone <this repository> && cd <repository folder>

# 1. Tell the Snowflake CLI how to reach your account (once).
snow connection add            # name it e.g. "solenne"; user with ACCOUNTADMIN

# 2. Install (about 5 minutes, most of it loading the history since 2024).
#    You are asked for a password for the demo users.
scripts/install.sh -c solenne

# 3. Check: the last table of each file shows PASS on every line.
snow sql -c solenne -f tests/sql/phase1_checks.sql
snow sql -c solenne -f tests/sql/phase2_checks.sql
```

From then on, new data arrives every morning at 06:00 (Paris time).

Then sign in to Snowsight with one of the demo users:

| User | Role | Sees |
|---|---|---|
| `DEMO_ANALYST` | `SOLENNE_ANALYST` | All regions, customer personal data generalised |
| `DEMO_MANAGER_LYON` | `SOLENNE_REGION_MANAGER` | Auvergne-Rhône-Alpes only |
| `DEMO_MANAGER_PACA` | `SOLENNE_REGION_MANAGER` | Provence-Alpes-Côte d'Azur only |
| `DEMO_DATA_SCIENTIST` | `SOLENNE_DATA_SCIENTIST` | All regions, clear personal data, ML schema |

Details: [docs/roles.md](docs/roles.md).

## The data

Marché Solenne has 44 stores (Hyper, Super, Proxi) across France, 575 products in 23 sub-categories and about 46 000 loyalty customers. Sales start on 1 January 2024 and continue every day: about 850 000 tickets and 2.8 million ticket lines by the end of 2026, plus a few thousand customer reviews.

The files come from a simulator ([generator/solenne_generator.py](generator/solenne_generator.py)) that plays the chain's till, CRM, catalogue and review systems. It is deterministic: a given day always produces the same files, whether it is generated alone or within a month, so a re-run can never change history. Values are those of a French source system (categories, channels, review text); dbt translates them into English labels for reporting.

Patterns hidden in the data, for the analyses to find:

| Pattern | Where to look |
|---|---|
| December peak, then November and summer | Tickets per day by month |
| Saturday busiest, Sunday mornings only | Tickets by weekday and hour |
| Toys sell in November–December, garden in March–June | Sales by sub-category and month |
| One private label (*Premier Prix*), about 30 % cheaper | Prices by brand |
| 25 % of loyalty customers stop coming | Last visit per customer |
| Lyon Confluence opens on 1 March 2025 and takes 30 % of the visits of Lyon Part-Dieu and Villeurbanne | Store sales before and after |
| Toulon closed for works from 2 to 22 June 2025 | Daily sales by store, anomaly detection |
| Toulon and Amiens get many more negative reviews | Ratings and review sentiment by store |
| 2 % of customers without home coordinates | Data quality tests |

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
- **Catch-up instead of "yesterday only".** The daily task generates every missing day up to yesterday and COPY loads every new file. If the account is idle for a week, the next run fills the gap; if it runs twice, the second run does nothing.
- **Least privilege for automation.** The ingestion procedures and tasks are owned by `SOLENNE_LOADER`, which can append to RAW and nothing else.
- **Cost guardrails.** XSMALL warehouses with 60-second auto-suspend, statement timeouts, and one monthly resource monitor (20 credits).

## Repository layout

```
setup/           numbered, idempotent SQL, run in order by scripts/install.sh
generator/       source-file simulator (Snowflake Python procedure) and its unit tests
scripts/         install.sh, teardown.sh
tests/sql/       checks run after installation
docs/            roles and access model
.github/         CI: sqlfluff, ruff, shellcheck, pytest
```

Run the local checks with `pip install sqlfluff ruff pytest`, then `sqlfluff lint setup tests`, `ruff check generator` and `pytest`.

## License

[MIT](LICENSE)
