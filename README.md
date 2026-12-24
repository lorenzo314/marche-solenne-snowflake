# Marché Solenne – a Snowflake data platform

A complete, runnable Snowflake data platform for a fictional French grocery chain: daily data loads, dbt transformations, a Streamlit dashboard, role-based security and monitoring. Clone it, run one script on a free Snowflake trial account, then sign in as different demo users to see different data and permissions.

> **Marché Solenne is a fictional company; all data is synthetic.**

**One dashboard, two users.** The analyst sees all 12 regions, the regional manager only their own. The app filters nothing: a row access policy in Snowflake decides.

![Sales overview page signed in as DEMO_ANALYST: 12 regions, 39.6 million euros of sales](docs/images/overview_analyst.png)

![The same page signed in as DEMO_MANAGER_LYON: one region, Auvergne-Rhône-Alpes, 6.6 million euros of sales](docs/images/overview_manager_lyon.png)

## Architecture

```
06:00 Paris, task graph owned by SOLENNE_LOADER
  DAILY_GENERATE_FILES  simulated source systems (Python procedure) write the missing
     │                  days of CSV files ─► internal stage @SOLENNE_RAW.LANDING.INBOUND
     └─ DAILY_LOAD_RAW  COPY INTO the RAW tables (load history: a file is never loaded twice),
                        then one row in OPS.RAW_LOAD_LOG
                                   │ stream
after every load, task graph owned by SOLENNE_TRANSFORMER (triggered, no schedule)
  DBT_TRIGGER ─► DBT_BUILD ─► DBT_SOURCE_FRESHNESS      dbt Projects on Snowflake
  RAW ──► STAGING (views) ──► CORE (incremental facts, dimensions) ──► MARTS (reporting tables)
consumers
  Streamlit sales dashboard (row access by region) · ML and Cortex AI scripts (optional)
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

**You need:** a Snowflake account where you have `ACCOUNTADMIN` (a [free trial](https://signup.snowflake.com/) works: Enterprise edition; tested on AWS Europe (Paris)), the [Snowflake CLI](https://docs.snowflake.com/en/developer-guide/snowflake-cli/installation/installation) (`snow`, version 3.15 or later), `openssl` and `bash`.

```bash
git clone https://github.com/lorenzo314/marche-solenne-snowflake.git
cd marche-solenne-snowflake

# 1. Tell the Snowflake CLI how to reach your account (once).
snow connection add            # name it e.g. "solenne"; user with ACCOUNTADMIN

# 2. Install (about 10 minutes: loading the history since 2024, the first dbt build,
#    then the dashboard).
#    You are asked for a password for the demo users.
scripts/install.sh -c solenne

# 3. Check: the last table of each file shows PASS on every line.
snow sql -c solenne -f tests/sql/phase1_checks.sql
snow sql -c solenne -f tests/sql/phase2_checks.sql   # loads twice: starts the dbt graph
# wait a few minutes for the dbt graph to finish, then:
snow sql -c solenne -f tests/sql/phase3_checks.sql
snow sql -c solenne -f tests/sql/phase4_checks.sql
snow sql -c solenne -f tests/sql/phase5_checks.sql   # M09–M11, M15: pass the day after
```

`phase5_checks.sql` reads the account's usage history, which is hours late, and needs the daily tasks to have run once: its last checks pass the day after the install.

From then on, new data arrives every morning at 06:00 (Paris time) and dbt runs right after the load.

Then sign in to Snowsight with one of the demo users and open the dashboard (**Projects > Streamlit > Marché Solenne – sales**; the first load after an install takes a few minutes):

| User | Role | Sees |
|---|---|---|
| `DEMO_ANALYST` | `SOLENNE_ANALYST` | All regions, customer personal data generalised |
| `DEMO_MANAGER_LYON` | `SOLENNE_REGION_MANAGER` | Auvergne-Rhône-Alpes only |
| `DEMO_MANAGER_PACA` | `SOLENNE_REGION_MANAGER` | Provence-Alpes-Côte d'Azur only |
| `DEMO_DATA_SCIENTIST` | `SOLENNE_DATA_SCIENTIST` | All regions, clear personal data, ML schema |

Details: [docs/roles.md](docs/roles.md). A guided tour of what each user sees, in worksheets and in the dashboard: [docs/security_demo.md](docs/security_demo.md).

## The data

Marché Solenne has 44 stores (Hyper, Super, Proxi) across France, 575 products in 23 sub-categories and about 47 000 loyalty customers. Sales start on 1 January 2024 and continue every day: about 850 000 tickets and 2.8 million ticket lines by the end of 2026, plus a few thousand customer reviews.

The files come from a simulator ([generator/solenne_generator.py](generator/solenne_generator.py)) that plays the chain's till, CRM, catalogue and review systems. It is deterministic: a given day always produces the same files, whether it is generated alone or within a month, so a re-run can never change history. Values are those of a French source system (categories, channels, review text); dbt translates them into English labels for reporting.

The simulator keeps some things simple. Every store draws its baskets from the same distribution, so the average basket is about 46 € everywhere, from convenience stores to hypermarkets: stores differ by their number of customers.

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
| Toulon and Amiens get more negative reviews (about 30 % against 21 %) | Ratings and review sentiment by store |
| 2 % of customers without home coordinates | Data quality tests |

## The models

dbt runs inside Snowflake ([dbt Projects on Snowflake](https://docs.snowflake.com/en/user-guide/data-engineering/dbt-projects-on-snowflake), dbt Core 1.11, no packages). The project is in [dbt/](dbt/).

| Schema | Models | Notes |
|---|---|---|
| `STAGING` | one view per RAW table, two seeds | English column names and labels (seeds translate the French source values), latest version of each store, product and customer |
| `CORE` | `dim_date`, `dim_stores`, `dim_products`, `dim_customers`, `fct_tickets`, `fct_ticket_lines`, `fct_reviews` | Facts and `dim_customers` are incremental: a daily run merges only the rows loaded since the last one. Customer birth date and home location carry the `PII` tag, so they are masked for analysts |
| `MARTS` | `daily_store_sales`, `monthly_category_sales`, `monthly_store_reviews`, `customer_rfm` | Every mart is created with the region row access policy in its `CREATE TABLE` statement: regional managers only ever see their regions |

83 dbt tests run with every build (keys, relationships, accepted values, complete label mappings, mart grain, a reconciliation of the daily mart with the ticket fact), plus source freshness after each build.

## The dashboard

A Streamlit app in `SOLENNE_APPS.DASHBOARDS`, deployed from [dashboard/](dashboard/) by `scripts/deploy_dashboard.sh`. It reads the marts only.

| Page | Shows |
|---|---|
| Sales overview | Sales, tickets, average basket and loyalty share; monthly trend; sales by region; store ranking. Filters: region, store format, period |
| Store detail | One store's sales by day, week or month; days without sales (Toulon was closed in June 2025); average sales by weekday |
| Categories | Monthly sales by category; seasonality of each sub-category (toys in November–December, garden in spring); private-label share of sales and of units |
| Reviews | Average rating and share of negative reviews by month; stores with the most negative reviews |
| Customers | Loyalty customers in RFM segments (champions, loyal, lapsed…) computed in Snowflake; segments by age band |

Toulon, seen by the manager of its region: three weeks without sales in June 2025.

![Store detail page for Toulon, weekly sales from April to August 2025, at zero for three weeks in June](docs/images/store_toulon.png)

Seasonality of each sub-category: toys in November–December, garden from March to June.

![Categories page: heatmap of monthly sales by sub-category](docs/images/categories_seasonality.png)

**Every query runs as the viewer.** A Streamlit app normally runs with its owner's rights, so a row access policy inside it sees the owner, not the person looking at the app: a classic pitfall. This app runs on the container runtime and queries through a *restricted caller's-rights* connection: Snowflake runs each query as the viewer, so the region policy and the masking apply to them, and the app filters nothing itself. The owner role has no data access at all. Details and the alternatives: [docs/security_demo.md](docs/security_demo.md).

**Cost.** The app's Python code runs on a one-node compute pool (`SOLENNE_DASHBOARD_POOL`, `CPU_X64_XS`); its queries run on `SOLENNE_BI_WH`. The app is a long-running service: it stops only after three days without a viewer, and the pool then suspends after 5 minutes. A demo account that is opened once therefore pays for about three days of one XS node. Compute pool credits are not covered by the resource monitor. To stop everything at once: `ALTER COMPUTE POOL solenne_dashboard_pool STOP ALL;` (the next viewer starts it again).

## Operations

Everything that watches the platform lives in `SOLENNE_ADMIN.MONITORING`, owned by its own role, `SOLENNE_MONITOR`. That role reads the pipeline's run logs and the account's usage history (the `SNOWFLAKE` database role `USAGE_VIEWER`), and none of the data.

| Object | What it does |
|---|---|
| Alert `NO_LOAD_TODAY` | 07:30 Paris: fires if no RAW load added rows today, whatever the cause (task suspended or failed, warehouse stopped by the resource monitor) |
| Alert `TASK_FAILED` | 07:30 Paris: fires once per failed pipeline task run |
| `ALERT_LOG` | One row each time an alert fires (a trial account cannot send email) |
| `DAILY_CREDITS` | Credits per day: each warehouse, the dashboard's compute pool, the serverless alerts |
| `QUERY_CREDITS` | Credits per day, user and query tag: what dbt costs, what each dashboard viewer costs |
| `AI_CREDITS` | AI credits per day and function, for the optional Cortex script in `extras/` |
| `TASK_RUNS` | Every task run, with its duration, error and return value (rows loaded, days generated) |

The alerts are serverless: no warehouse starts for a one-second check. The views read `SNOWFLAKE.ACCOUNT_USAGE`, which can be up to 8 hours late. Queries, and drills that make each alert fire on purpose: [docs/operations.md](docs/operations.md).

## Extras: ML and AI, tested against known answers

Three optional scripts in [extras/](extras/), run by the data scientist role in `SOLENNE_APPS.ML`. The simulator knows what happened in its data, so each script compares the model with the truth or with a simple rule, and says so when the model loses.

| Script | Question | Result |
|---|---|---|
| `anomaly_detection.sql` (`SNOWFLAKE.ML.ANOMALY_DETECTION`) | Which stores had an abnormally bad week? | Finds the three weeks of the Toulon closure, with 3 false alarms in 559 store-weeks. The model's 99 % interval alone flagged 40 weeks; the script adds a business threshold, chosen on these same data |
| `sales_forecast.sql` (`SNOWFLAKE.ML.FORECAST`) | Does the model beat "same week last year"? | No. On eight known weeks before Christmas 2026, the average error is 4.3 % for the model and 2.1 % for the simple rule |
| `review_sentiment.sql` (Cortex `AI_SENTIMENT`, `AI_CLASSIFY`) | What do customers complain about? | Complaint rates within 0.1 point of the true ones. The first version used the aspects of `AI_SENTIMENT`: 39 of the 74 complaints it reported were wrong |

```bash
snow sql -c solenne -f extras/anomaly_detection.sql
snow sql -c solenne -f extras/sales_forecast.sql
snow sql -c solenne -f extras/review_sentiment.sql   # AI credits; see the requirements in the file
snow sql -c solenne -f tests/sql/phase6_checks.sql   # after all three
```

The first two use warehouse time only. The third needs Cortex AI: on a trial account, a payment card, and in some regions cross-region inference. It scores each distinct text once (60 texts for about 3 000 reviews), so its cost is negligible; `MONITORING.AI_CREDITS` shows it.

## Teardown

```bash
scripts/teardown.sh -c solenne
```

This removes every object the repository created: users, databases, warehouses, resource monitor, compute pool and roles. The repository changes no account parameter.

## Design choices

- **Plain, idempotent SQL run by the Snowflake CLI.** Every setup file can be run again: `CREATE OR ALTER` for databases, schemas, roles, tables and policies; `IF NOT EXISTS` + `ALTER` for warehouses and the resource monitor. The next step for a real team would be Terraform or Snowflake DCM Projects.
- **Functional roles on top of database roles.** Users get one functional role; access is granted per schema through database roles, defined in one file. See [docs/roles.md](docs/roles.md).
- **Managed access schemas.** Object owners (dbt, the loader) cannot grant access; only the platform admin can.
- **One environment.** Database names are fixed (`SOLENNE_*`). A DEV/PROD split would prefix them.
- **Runs on a trial account.** Internal stage only (no cloud bucket), so files are loaded by a scheduled task, not Snowpipe auto-ingest. Cortex AI is used only in an optional script (`extras/review_sentiment.sql`), because a trial account needs a payment card for it.
- **Catch-up instead of "yesterday only".** The daily task generates every missing day up to yesterday and COPY loads every new file. If the account is idle for a week, the next run fills the gap; if it runs twice, the second run does nothing.
- **Least privilege for automation.** The ingestion procedures and tasks are owned by `SOLENNE_LOADER`, which can append to RAW and nothing else. dbt and its tasks are owned by `SOLENNE_TRANSFORMER`, which reads RAW and writes ANALYTICS.
- **Event-driven dbt, not a second schedule.** A task graph has one owner, so ingestion and dbt cannot share one without a role that can do both. Instead the loader writes a row to a load log after its last COPY; a stream on that log triggers the transformer's dbt graph. dbt never runs on a half-loaded day, and never waits for a fixed time.
- **Governance applied by dbt, without gaps.** Marts get the region policy inside `CREATE TABLE` (dbt-snowflake `row_access_policy`), so a rebuilt mart is never readable without it. `dim_customers` is incremental, so its PII tags stay on between builds.
- **Dashboard queries with the viewer's rights.** Restricted caller's rights (container runtime) instead of owner's rights plus filtering in the app: the security boundary stays in the policies, not in Python code. Python packages come from Snowflake's shared PyPI repository, because trial accounts cannot use external access integrations.
- **Monitoring with its own role.** Alerts run with their owner's privileges, like tasks. `SOLENNE_MONITOR` can read run logs and usage history and nothing else. It uses the `SNOWFLAKE` database roles `USAGE_VIEWER` and `ALERT_VIEWER` rather than `IMPORTED PRIVILEGES` on the whole `SNOWFLAKE` database, and not `GOVERNANCE_VIEWER`, which would show the text of every query in the account.
- **Alert on outcomes, once.** `NO_LOAD_TODAY` checks that rows arrived, not that a task ran. `TASK_FAILED` uses the alert's own schedule to report each failure exactly once, allowing for the delay of `ACCOUNT_USAGE`.
- **Cost guardrails.** XSMALL warehouses with 60-second auto-suspend, statement timeouts, and one monthly resource monitor (20 credits). The cost views cover what the monitor does not: the dashboard's compute pool, the serverless alerts and Cortex AI.

## Repository layout

```
setup/           numbered, idempotent SQL, run in order by scripts/install.sh
generator/       source-file simulator (Snowflake Python procedure) and its unit tests
dbt/             dbt project: seeds, staging, core, marts, tests
dashboard/       Streamlit app: pages, project definition (snowflake.yml), Python packages
extras/          optional SQL, run by hand after the install: anomaly detection, sales forecast,
                 review sentiment (Cortex AI)
scripts/         install.sh, deploy_dashboard.sh, teardown.sh
tests/sql/       checks run after installation
docs/            roles and access model, security demo, operations, screenshots
.github/         CI: sqlfluff, ruff, shellcheck, pytest, dbt parse
```

Run the local checks with `pip install sqlfluff ruff pytest "dbt-core~=1.11.0" "dbt-snowflake~=1.11.0"`, then `sqlfluff lint setup extras tests`, `ruff check generator dashboard`, `pytest` and `dbt parse --project-dir dbt --profiles-dir dbt`.

## How it was built

Written with the help of Claude, Anthropic's AI assistant, from the material of a two-day Snowflake course (December 2026). Every step was run and checked on a Snowflake trial account before it was committed.

## License

[MIT](LICENSE)
