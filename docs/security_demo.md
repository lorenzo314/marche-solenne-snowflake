# Security demo

Four demo users show what the access model does: the same queries and the same dashboard give each of them different rows and different values. Sign in to Snowsight with each user (a private browser window per user is easiest) and the demo password chosen at install.

| User | Role (default) | Warehouse (default) | Region access | Personal data |
|---|---|---|---|---|
| `DEMO_ANALYST` | `SOLENNE_ANALYST` | `SOLENNE_BI_WH` | All regions | Generalised |
| `DEMO_MANAGER_LYON` | `SOLENNE_REGION_MANAGER` | `SOLENNE_BI_WH` | Auvergne-Rhône-Alpes | No access to customers |
| `DEMO_MANAGER_PACA` | `SOLENNE_REGION_MANAGER` | `SOLENNE_BI_WH` | Provence-Alpes-Côte d'Azur | No access to customers |
| `DEMO_DATA_SCIENTIST` | `SOLENNE_DATA_SCIENTIST` | `SOLENNE_DS_WH` | All regions | Exact values |

Two policies do the work, both in `SOLENNE_ADMIN.GOVERNANCE` ([setup/06_governance.sql](../setup/06_governance.sql)):

- **`REGION_RAP`**, a row access policy on the `REGION` column of every mart: analysts, data scientists and the transformer see every row; anyone else sees the regions mapped to their user in `USER_REGION_MAP`.
- **The `PII` tag and its masking policies**: the birth date is cut to the year (1 January) and home coordinates are rounded to 0.1° (about 10 km), except for data scientists and the transformer.

## 1. Rows: the region policy

In a worksheet, as each user:

```sql
SELECT region, COUNT(DISTINCT store_id) AS stores, SUM(sales_amount) AS sales
FROM solenne_analytics.marts.daily_store_sales
GROUP BY region
ORDER BY region;
```

| User | Result |
|---|---|
| `DEMO_ANALYST`, `DEMO_DATA_SCIENTIST` | 12 regions, 44 stores |
| `DEMO_MANAGER_LYON` | 1 row: Auvergne-Rhône-Alpes |
| `DEMO_MANAGER_PACA` | 1 row: Provence-Alpes-Côte d'Azur |

The query is the same and nothing in it filters: the policy adds the filter for each user. A regional manager cannot remove it, and `SELECT COUNT(*)` gives them their region's count, not the total.

## 2. Values: masking of personal data

As `DEMO_ANALYST`, then as `DEMO_DATA_SCIENTIST`:

```sql
SELECT customer_id, birth_date, home_latitude, home_longitude
FROM solenne_analytics.core.dim_customers
ORDER BY customer_id
LIMIT 5;
```

| User | `BIRTH_DATE` | `HOME_LATITUDE` / `HOME_LONGITUDE` |
|---|---|---|
| `DEMO_ANALYST` | 1 January of the birth year (e.g. `1987-01-01`) | Rounded to one decimal (e.g. `45.8`, `4.8`) |
| `DEMO_DATA_SCIENTIST` | Exact date | Exact coordinates |

The analyst can still count customers by age band or by area; they cannot find a person's birthday or home. The policies are attached to the tag, not to the columns: dbt re-applies the tag on every build (`set_pii_tags` macro), and any new column tagged `PII` is masked without a new policy.

As `DEMO_MANAGER_LYON`, the same query fails (`Object ... does not exist or not authorized`): regional managers read the marts only, which hold no personal data.

## 3. The dashboard: the policies apply to the viewer

Open **Projects > Streamlit > Marché Solenne – sales** as each user. The sidebar shows who is signed in; the Sales overview says which regions are visible.

| User | Sales overview | Store detail: store list | Customers |
|---|---|---|---|
| `DEMO_ANALYST`, `DEMO_DATA_SCIENTIST` | All 12 regions | 44 stores | All regions |
| `DEMO_MANAGER_LYON` | Auvergne-Rhône-Alpes | Its stores only | Customers of its stores only |
| `DEMO_MANAGER_PACA` | Provence-Alpes-Côte d'Azur | Its stores only (Toulon closed in June 2025) | Customers of its stores only |

### Why this needs restricted caller's rights

A Streamlit app normally runs with its **owner's** rights. Inside the app, `CURRENT_USER()` and `IS_ROLE_IN_SESSION()` then describe the owner, not the person looking at the app, and a row access policy built on them gives every viewer the same rows: all of them if the owner role is exempt, none if it is not. Filtering in the app code instead (`WHERE region = ...` from `st.user`) works, but makes the app part of the security boundary: one missing filter and a manager sees the whole chain.

This dashboard runs on the **container runtime** and sends every query through `st.connection("snowflake-callers-rights")`: Snowflake runs them as the viewer, with the viewer's default role, so `REGION_RAP` and the masking policies apply exactly as in a worksheet. The app filters nothing itself.

"Restricted" means the app may use only the viewer privileges listed in **caller grants** ([setup/12_dashboard.sql](../setup/12_dashboard.sql)): USAGE on the marts database and schema, SELECT on the mart tables, USAGE on the BI warehouse. The owner role, `SOLENNE_DASHBOARD_OWNER`, has no SELECT of its own: if the app's code used its own connection, it would read nothing.

Two details that matter in practice:

- **Cache per viewer.** Query results are cached with `st.cache_data(scope="session")`: a cache shared between sessions would show one viewer's rows to the next.
- **Warehouse.** A caller's-rights session starts on the viewer's default warehouse; the app switches it to `SOLENNE_BI_WH`, so all dashboard queries are billed in one place.

## 4. Checks

`tests/sql/phase3_checks.sql` (D09–D12) checks sections 1 and 2 role by role; `tests/sql/phase4_checks.sql` checks the app, the owner role (no data access), the caller grants and who can open the app. What a viewer sees inside the app is checked by hand, with the table in section 3.
