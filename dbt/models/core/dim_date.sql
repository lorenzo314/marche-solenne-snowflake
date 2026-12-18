-- Calendar from the first day of sales history to the end of next year,
-- one row per day. ISO weeks (Monday = 1), English names.
WITH numbers AS (
    -- SEQ4 can leave gaps: ROW_NUMBER gives a gap-free 0, 1, 2...
    SELECT ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1 AS n
    FROM TABLE(GENERATOR(ROWCOUNT => 5000))
),

days AS (
    SELECT DATEADD('day', n, '2024-01-01'::DATE) AS date_day
    FROM numbers
)

SELECT
    date_day,
    YEAR(date_day) AS year,
    QUARTER(date_day) AS quarter,
    MONTH(date_day) AS month,
    TO_CHAR(date_day, 'MMMM') AS month_name,
    DATE_TRUNC('month', date_day) AS month_start,
    YEAROFWEEKISO(date_day) AS iso_year,
    WEEKISO(date_day) AS iso_week,
    DATE_TRUNC('week', date_day) AS week_start,
    DAYOFWEEKISO(date_day) AS day_of_week,
    DECODE(
        DAYOFWEEKISO(date_day),
        1, 'Monday', 2, 'Tuesday', 3, 'Wednesday', 4, 'Thursday',
        5, 'Friday', 6, 'Saturday', 7, 'Sunday'
    ) AS day_name,
    DAYOFWEEKISO(date_day) >= 6 AS is_weekend
FROM days
WHERE date_day <= DATE_FROM_PARTS(YEAR(CURRENT_DATE()) + 1, 12, 31)
