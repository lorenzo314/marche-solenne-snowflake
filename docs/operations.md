# Operations

How the platform is watched: what runs when, where to look, what the alerts do, and how to make one fire on purpose. Everything here lives in `SOLENNE_ADMIN.MONITORING` and is created by [setup/13_monitoring.sql](../setup/13_monitoring.sql).

## A day on the platform (Paris time)

| Time | What runs | Owner | Where it shows |
|---|---|---|---|
| 06:00 | `DAILY_GENERATE_FILES` → `DAILY_LOAD_RAW` | `SOLENNE_LOADER` | `OPS.RAW_LOAD_LOG`, `MONITORING.TASK_RUNS` |
| right after | `DBT_TRIGGER` → `DBT_BUILD` → `DBT_SOURCE_FRESHNESS` | `SOLENNE_TRANSFORMER` | `OPS.DBT_TRIGGER_LOG`, `MONITORING.TASK_RUNS` |
| 07:30 | alerts `NO_LOAD_TODAY` and `TASK_FAILED` | `SOLENNE_MONITOR` | `MONITORING.ALERT_LOG` when they fire |
| any time | the dashboard | its viewers | `MONITORING.QUERY_CREDITS` (workload `dashboard`) |

## Who can see what

`SOLENNE_MONITOR` owns the alerts, the alert log and the four views. It reads the pipeline's run logs (`OPS`) and the account's usage history through the `SNOWFLAKE` database role `USAGE_VIEWER`. It has no access to RAW or ANALYTICS: the alerts watch the pipeline, not the sales. The views run with their owner's privileges, so a reader only needs `SOLENNE_ADMIN.AR_MONITORING_R`. Today only the platform admin role reads them, because it inherits the monitor role. See [roles.md](roles.md).

The examples below run as the platform admin:

```sql
USE ROLE solenne_platform_admin;
USE WAREHOUSE solenne_bi_wh;
-- The views use Paris dates; the session may be in another time zone.
SET today_paris = CONVERT_TIMEZONE('Europe/Paris', CURRENT_TIMESTAMP())::DATE;
```

## The views

The views read `SNOWFLAKE.ACCOUNT_USAGE`, which is late. Metering can be up to 3 hours behind, task history up to 45 minutes, query attribution up to 8 hours. Today's figures are incomplete; yesterday's are final. All dates are Paris dates, and only the platform's own objects are included (`AI_CREDITS` recognises its queries by their tag).

| View | One row per | Use it for |
|---|---|---|
| `DAILY_CREDITS` | day × source × object | The bill: warehouses, the dashboard compute pool, serverless alerts |
| `QUERY_CREDITS` | day × warehouse × user × query tag | Who used the warehouses: dbt (`solenne_dbt`), the dashboard per viewer (`solenne_dashboard`) |
| `AI_CREDITS` | day × query tag × function × model | Cortex AI functions (`extras/`), in AI credits. They have their own price, so do not add them to the other views |
| `TASK_RUNS` | task run | What ran, how long it took, why it failed, what it did (`RETURN_VALUE`) |

Credits per source over the last 30 days:

```sql
SELECT source, object_name, SUM(credits) AS credits
FROM solenne_admin.monitoring.daily_credits
WHERE usage_date >= $today_paris - 30
GROUP BY ALL
ORDER BY credits DESC;
```

What dbt and each dashboard viewer cost:

```sql
SELECT workload, user_name, SUM(query_count) AS queries, SUM(credits) AS credits
FROM solenne_admin.monitoring.query_credits
WHERE usage_date >= $today_paris - 30 AND workload <> 'other'
GROUP BY ALL
ORDER BY credits DESC;
```

`QUERY_CREDITS` totals less than `DAILY_CREDITS`. Query attribution leaves out queries of about 100 ms or less and the idle time before a warehouse suspends. The difference is the price of keeping warehouses warm. Two statements per dashboard session have no tag: the `USE WAREHOUSE` sent before the tag is set, and the `ALTER SESSION` that sets it.

Yesterday's pipeline, with what each task did:

```sql
SELECT task_name, state, duration_s, return_value, error_message
FROM solenne_admin.monitoring.task_runs
WHERE run_date = $today_paris - 1
ORDER BY scheduled_time;
```

`DAILY_GENERATE_FILES`, `DAILY_LOAD_RAW` and `DBT_TRIGGER` set a JSON return value with `SYSTEM$SET_RETURN_VALUE`: the days generated, the rows added to each RAW table, and the loads consumed. Without that call, `RETURN_VALUE` stays empty whatever the procedure returns. The two dbt tasks run `EXECUTE DBT PROJECT` and cannot set one; their results are on the dbt project's page in Snowsight. For the last few minutes, read `TABLE(solenne_admin.information_schema.task_history(...))` instead, which has no delay.

Not covered: storage (a few MB) and cloud services credits (billed only above 10% of the day's warehouse credits).

## The alerts

Both alerts are serverless: Snowflake supplies the compute, with no warehouse to resume for a check that takes a second. Their credits appear in `DAILY_CREDITS` under source `serverless alert`. Like the dashboard's compute pool, they are outside the resource monitor, which only covers warehouses.

| Alert | Fires when | Why this way |
|---|---|---|
| `NO_LOAD_TODAY` | At 07:30, no RAW load *added rows* today | It watches the result, not the tasks, so it catches every cause: a suspended or failed task, a warehouse stopped by the resource monitor, a generator that wrote nothing. A load of 0 rows (a manual re-run) does not count. |
| `TASK_FAILED` | At 07:30, a task in `SOLENNE_ADMIN` failed since the last check | Each run looks at the window since the previous successful run (`SNOWFLAKE.ALERT.LAST_SUCCESSFUL_SCHEDULED_TIME()`), so a failure is reported once. The window ends one hour before the run, because task history can be 45 minutes late: a failure must be visible before its window is checked, or it would fall between two windows. |

When an alert fires, its action writes one row to `MONITORING.ALERT_LOG` (one per failed run for `TASK_FAILED`). The row has a one-line message and, in `DETAILS`, the condition's row, read with `RESULT_SCAN(SNOWFLAKE.ALERT.GET_CONDITION_QUERY_UUID())`. A trial account cannot send email. In production the action would also call `SYSTEM$SEND_SNOWFLAKE_NOTIFICATION` with an email or webhook integration.

```sql
SELECT logged_at, alert_name, message FROM solenne_admin.monitoring.alert_log ORDER BY logged_at DESC;

-- Every run of the alerts, fired or not (no delay):
SELECT name, state, scheduled_time, sql_error_message
FROM TABLE(solenne_admin.information_schema.alert_history(
    scheduled_time_range_start => DATEADD('day', -2, CURRENT_TIMESTAMP())))
WHERE database_name = 'SOLENNE_ADMIN'
ORDER BY scheduled_time DESC;
```

`phase5_checks.sql` runs both alerts once (`EXECUTE ALERT`) and expects `CONDITION_FALSE`. If a real failure is waiting to be reported, M14 shows `TRIGGERED` and the failure goes to the log: that is the alert doing its job.

## Drills: make an alert fire

### TASK_FAILED (about 70 minutes, mostly waiting)

Create a task that always fails, run it once, wait until task history shows it and the alert's window covers it, then run the alert:

```sql
-- 1. A task that divides by zero, created and run by the loader.
USE ROLE solenne_loader;
CREATE TASK solenne_admin.ops.drill_failing_task
    WAREHOUSE = solenne_load_wh
    COMMENT = 'Drill: always fails. Drop after the drill.'
AS
    SELECT 1 / 0;
EXECUTE TASK solenne_admin.ops.drill_failing_task;

-- 2. More than an hour later (45 minutes of history delay, plus the alert's
--    one-hour shift):
USE ROLE solenne_platform_admin;
USE WAREHOUSE solenne_bi_wh;
EXECUTE ALERT solenne_admin.monitoring.task_failed;
-- A few seconds later:
SELECT logged_at, alert_name, message, details
FROM solenne_admin.monitoring.alert_log
ORDER BY logged_at DESC;
-- Expected: TASK_FAILED, "Task DRILL_FAILING_TASK failed: Division by zero"

-- 3. Clean up.
USE ROLE solenne_loader;
DROP TASK solenne_admin.ops.drill_failing_task;
```

The failed run stays in `TASK_RUNS`, since history is history.

### NO_LOAD_TODAY (overnight)

Suspend the morning graph in the evening, and the alert fires at 07:30 the next day. Then resume it and let the catch-up fill the gap:

```sql
-- Evening:
USE ROLE solenne_loader;
ALTER TASK solenne_admin.ops.daily_generate_files SUSPEND;

-- Next morning, after 07:30: a NO_LOAD_TODAY row in MONITORING.ALERT_LOG. Then:
ALTER TASK solenne_admin.ops.daily_generate_files RESUME;
EXECUTE TASK solenne_admin.ops.daily_generate_files;
-- The generator writes the missing day, the load adds its rows, dbt runs.
```

Only `DAILY_GENERATE_FILES` needs suspending: the rest of the graph runs after it.
