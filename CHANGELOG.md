# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [1.0.0] - 2026-12-24

First public release.

### Fixed
- Docs checked against the code: account privileges of the platform admin and grants on Streamlit apps (`docs/roles.md`), number of views (`docs/operations.md`), customer count, tested region, share of negative reviews and clone address (README), outdated comments in `02_warehouses.sql` and `stg_feedback__reviews.sql`.

## [0.6.0-phase6] - 2026-12-24

### Added
- Phase 6, extras (optional, not run by `install.sh`):
  - `extras/anomaly_detection.sql`: Snowflake ML anomaly detection on weekly sales per store, in `SOLENNE_APPS.ML`, owned by the data scientist role. Trained on the weeks before May 2025, it scores May to July 2025 and lists the abnormally low weeks (Toulon's closure in June 2025). CI lints `extras/`.
  - `extras/sales_forecast.sql`: Snowflake ML forecast of the chain's weekly sales, tested on eight known weeks (26 October to 20 December 2026) against the same week last year. The simple rule wins: 2.1 % average error, 4.3 % for the model.
  - `extras/review_sentiment.sql`: Cortex AI on the French review texts: overall sentiment (`AI_SENTIMENT`) and main complaint (`AI_CLASSIFY`), checked against the known answers of the simulator. Each distinct text is scored once (60 texts for 3 000 reviews). Needs a payment card on a trial account; changes no account parameter.
  - `tests/sql/phase6_checks.sql` (X01–X10): the extras, their owner and readers, and their results against the known answers in the data.
  - README section "Extras": the three scripts and their results. The "work in progress" banner is gone.
  - README: screenshots of the dashboard as three demo users (`docs/images/`).
- View `MONITORING.AI_CREDITS`: AI credits of the Cortex AI functions, per day, query tag, function and model. `phase5_checks.sql` M07 and M08 expect it.

### Fixed
- Minimum Snowflake CLI version: 3.15 everywhere (`install.sh` said 3.13, the README 3.14). `install.sh` now stops early if the CLI has no `--dbt-version` option.
- `docs/operations.md`: the alert history query used a column that does not exist (`error_message` instead of `sql_error_message`).
- `extras/review_sentiment.sql`: the main complaint comes from `AI_CLASSIFY`. The aspects of `AI_SENTIMENT` marked topics the text does not mention as negative: 39 of 74 reported complaints were wrong.
- `extras/anomaly_detection.sql`: `IS_DROP` also requires sales below half of the expected amount. The 99 % interval alone flagged 7 % of the weeks, 27 of them as drops; the new rule keeps 6, including the three weeks of the Toulon closure.

## [0.5.0-phase5] - 2026-12-23

### Added
- Phase 5, operations:
  - Functional role `SOLENNE_MONITOR` (granted to the platform admin): owns the alerts and the cost and usage views. `EXECUTE ALERT`, `EXECUTE MANAGED ALERT`, and the `SNOWFLAKE` database roles `USAGE_VIEWER` and `ALERT_VIEWER` instead of `IMPORTED PRIVILEGES`. Access roles `SOLENNE_ADMIN.AR_MONITORING_R` / `_RW`; the monitor also reads the run logs (`AR_OPS_R`). Teardown drops the role.
  - `tests/sql/phase5_checks.sql` (M01–M06): the monitor role's privileges and the `MONITORING` access roles.
  - `setup/13_monitoring.sql`, run by `install.sh`: views on `SNOWFLAKE.ACCOUNT_USAGE` in `SOLENNE_ADMIN.MONITORING`, owned by the monitor: `DAILY_CREDITS` (credits per Paris day of the warehouses, the dashboard compute pool and serverless alerts), `QUERY_CREDITS` (per day, warehouse, user and query tag: dbt, dashboard), `TASK_RUNS` (every pipeline task run). Checks M07–M11.
  - Serverless alerts in `SOLENNE_ADMIN.MONITORING`, owned by the monitor, checked at 07:30 Paris: `NO_LOAD_TODAY` (no RAW load added rows today) and `TASK_FAILED` (a pipeline task failed since the last check). Both write to `MONITORING.ALERT_LOG` (no email on a trial account). Checks M12–M14, including a fire drill with `EXECUTE ALERT`.
  - Task return values: `DAILY_GENERATE_FILES`, `DAILY_LOAD_RAW` and `DBT_TRIGGER` call `SYSTEM$SET_RETURN_VALUE` with what the run did, as JSON (days generated, rows added per RAW table, loads consumed), visible in `TASK_HISTORY` and `MONITORING.TASK_RUNS`. Check M15.
  - The dashboard tags its queries (`QUERY_TAG = 'solenne_dashboard'` on the viewer's session), so `MONITORING.QUERY_CREDITS` shows its cost per viewer (workload `dashboard`). Check M10 now expects `dashboard,dbt`.
  - `docs/operations.md`: daily timeline, the views with example queries, the alerts, and drills that make each alert fire. README: section "Operations", design choices, quick start runs `phase5_checks.sql`.
- README section "How it was built": credit for the AI assistance.

### Fixed
- `install.sh`: the final "Next steps" list `phase4_checks.sql` and `phase5_checks.sql`.
- `phase5_checks.sql` M14: pick the latest run of each alert in a subquery; `QUALIFY` next to `LISTAGG` failed with 000979.

### Changed
- `phase1_checks.sql` C01, C02, C09: 8 functional roles, 4 access roles in `SOLENNE_ADMIN`; new C21: what the monitor role sees.

## [0.4.0-phase4] - 2026-12-21

### Added
- Phase 4, dashboard and security demo:
  - Functional role `SOLENNE_DASHBOARD_OWNER`: owns the Streamlit apps, has no data access of its own. Access role `SOLENNE_APPS.AR_DASHBOARDS_RW` (create Streamlit apps).
  - `setup/12_dashboard.sql`: compute pool `SOLENNE_DASHBOARD_POOL` (one `CPU_X64_XS` node) and caller grants so the app reads the marts with the viewer's privileges (restricted caller's rights): the region policy and masking apply to the person looking at the app.
  - `CREATE COMPUTE POOL` and `MANAGE CALLER GRANTS` for the platform admin role.
  - Teardown drops the compute pool and the new role.
  - `dashboard/`: Streamlit app `SOLENNE_APPS.DASHBOARDS.SOLENNE_DASHBOARD` (container runtime, Streamlit 1.53.1 from Snowflake's shared PyPI repository). Every query runs as the viewer, on `SOLENNE_BI_WH`, and is cached per viewer. Page "Sales overview" (KPIs, monthly trend, sales by region, store ranking; region, format and period filters).
  - Dashboard pages "Store detail" (daily or weekly sales, days without sales, weekday profile) and "Categories" (monthly sales by category, seasonality heatmap by sub-category, private-label share of sales and units).
  - Dashboard pages "Reviews" (average rating and negative share by month, stores with the most negative reviews) and "Customers" (RFM segments computed in Snowflake: only counts and averages reach the app; segments by age band).
  - `tests/sql/phase4_checks.sql` (S01–S13): the app, its runtime and PyPI repository, the compute pool, the owner role without data access, caller grants, who can open the app and use its warehouse.
  - `docs/security_demo.md`: what each demo user sees in worksheets and in the dashboard, and why the dashboard uses restricted caller's rights. README: dashboard section.
  - `scripts/deploy_dashboard.sh`: deploys the app and attaches Snowflake's PyPI repository (`snowflake.yml` has no setting for it). `install.sh` runs it last.

### Fixed
- `phase4_checks.sql`: S03 reads the PyPI repository from `SHOW STREAMLITS` (`DESCRIBE STREAMLIT` does not show it), through a subquery because `OBJECT_CONSTRUCT(*)` is not allowed in WHERE (002079); S06 lists the stage the CLI creates and the container service the app runs as.
- `phase4_checks.sql`: select a warehouse first (`RESULT_SCAN` failed with 000606 when the installer's session had none).
- `.gitignore`: `dashboard/output/`, the bundle the Snowflake CLI builds on every dashboard deploy.
- `12_dashboard.sql`: Python packages come from Snowflake's shared PyPI repository instead of an external access integration, which trial accounts refuse (error 509009).

### Changed
- `SOLENNE_DATA_SCIENTIST` can use `SOLENNE_BI_WH`, where the dashboard runs its queries.
- `phase1_checks.sql` C01, C02, C09: 7 functional roles, 4 access roles in `SOLENNE_APPS`.

## [0.3.0-phase3] - 2026-12-18

### Added
- Phase 3, dbt transformations:
  - `dbt/`: dbt project for dbt Projects on Snowflake (dbt Core 1.11, no packages), deployed as `SOLENNE_ADMIN.OPS.SOLENNE_DBT` and owned by `SOLENNE_TRANSFORMER`. Sources with freshness rules, two seeds that translate the French source values into English labels, six staging views (latest version of each master-data key). 83 dbt tests in all.
  - `scripts/install.sh` deploys the project (`snow dbt deploy`, dbt Core pinned to 1.11.11) and runs a first `dbt build`.
  - `SOLENNE_ADMIN.OPS.RAW_LOAD_LOG` (owned by the loader, change tracking on): one row per successful RAW load, the hand-off to dbt.
  - Access role `SOLENNE_ADMIN.AR_OPS_R` (read the run logs). `AR_OPS_RW` can also create tables, streams and dbt projects in `OPS`; the transformer gets it, and `EXECUTE TASK`.
  - `phase2_checks.sql` P23, P24: the load log records every run and has change tracking.
  - dbt CORE: `dim_date`, `dim_stores`, `dim_products`, `dim_customers` (incremental, PII tags set by a post-hook) and the incremental facts `fct_tickets`, `fct_ticket_lines`, `fct_reviews`.
  - dbt MARTS: `daily_store_sales` (zero rows for days without sales), `monthly_category_sales`, `monthly_store_reviews`, `customer_rfm` (recency, frequency, monetary scores). Every mart is created with the region row access policy in its `CREATE TABLE` statement.
  - Custom generic test `unique_combination` and a reconciliation test (daily mart = ticket fact).
  - `setup/11_dbt_tasks.sql`: task graph owned by the transformer, `DBT_TRIGGER` (triggered by a stream on `RAW_LOAD_LOG`, logs to `DBT_TRIGGER_LOG`) → `DBT_BUILD` → `DBT_SOURCE_FRESHNESS`. dbt runs after every RAW load.
  - `tests/sql/phase3_checks.sql`: 17 checks (project object, row counts against RAW, PII tags, policy references, what ANALYST, REGION_MANAGER and DATA_SCIENTIST see, a second incremental run merges nothing, tasks, stream, last graph run).
  - CI parses the dbt project (`dbt parse`, dbt Core 1.11).

### Changed
- `LOAD_RAW_FILES` writes one row to `RAW_LOAD_LOG` after its last COPY, also when no new file arrived.
- `09_seed_history.sql` pauses the dbt task graph during a re-install; `11_dbt_tasks.sql` resumes it.

### Fixed
- `phase3_checks.sql` D13: no longer reads the query history, where `ROWS_PRODUCED` of a MERGE that changes nothing is not 0 (66 546 reported, dbt: 0). It runs the incremental models once, then counts the staging rows each model would still pick up: all must be 0. (An earlier fix, which qualified `QUERY_HISTORY_BY_WAREHOUSE` with a database, is replaced by this one.)
- `phase3_checks.sql` D16: skipped trigger evaluations (stream empty, the normal state between loads) no longer count as the last run.

## [0.2.0-phase2] - 2026-12-17

### Added
- Phase 2, daily ingestion:
  - `generator/solenne_generator.py`: deterministic simulator of the source systems (tills, CRM, catalogue, reviews), standard library only, with pytest unit tests. Keeps the course data story (December peak, Lyon Confluence opening, Toulon closure, churn, negative reviews in Toulon and Amiens…). Source values stay in French.
  - `08_ingestion.sql`: code stage and two procedures owned by `SOLENNE_LOADER`, `GENERATE_SOURCE_FILES` (catch-up of every missing day, monthly files for complete past months, daily files otherwise) and `LOAD_RAW_FILES` (COPY INTO with load metadata).
  - `09_seed_history.sql`: history from 1 January 2024 to yesterday.
  - `10_tasks.sql`: task graph `DAILY_GENERATE_FILES` (06:00 Europe/Paris) → `DAILY_LOAD_RAW`.
  - `tests/sql/phase2_checks.sql`: 22 checks (idempotency, completeness, consistency, business patterns, tasks).
  - Access role `SOLENNE_ADMIN.AR_OPS_RW`; `EXECUTE TASK` for the loader.
  - CI workflow (sqlfluff, ruff, shellcheck, pytest), also runnable by hand, and `pyproject.toml`.

### Fixed
- `08_ingestion.sql`: `EXECUTE AS OWNER` after `COMMENT` in both procedures (syntax error 001003).
- `phase2_checks.sql` P19, P21: return 'true'/'false' text, as a BOOLEAN session variable is refused in a VALUES clause (error 002014).

### Changed
- `phase1_checks.sql` C16: the loader now also sees `SOLENNE_ADMIN`. The result column is named `outcome`.

## [0.1.0-phase1] - 2026-12-15

### Fixed
- `04_grants.sql`: grant READ together with WRITE on landing stages to `AR_LANDING_RW` (Snowflake error 003511, privilege order violation).
- `phase1_checks.sql` C09: count access roles with `STARTSWITH` (Snowflake `LIKE` has no default escape character, so `'AR\\_%'` matched nothing).

### Added
- Phase 1, core platform: preflight check, functional roles and hierarchy, four XSMALL warehouses under a monthly resource monitor, four databases with managed-access schemas, per-schema access roles (database roles) with future grants, RAW tables with load-metadata columns, landing stage and CSV file format, tag-based PII masking and region row access policy, service users (key pair) and demo users.
- `scripts/install.sh` and `scripts/teardown.sh`.
- `tests/sql/phase1_checks.sql`: 20 checks on objects, grants and what each role can see.
- `docs/roles.md`: role and access model.
