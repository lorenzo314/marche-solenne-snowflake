{#
    Fails when two rows share the same values in `columns`: checks the grain
    of a table whose key spans several columns (no packages in this project,
    so no dbt_utils.unique_combination_of_columns).
#}
{% test unique_combination(model, columns) %}

SELECT
    {{ columns | join(', ') }},
    COUNT(*) AS row_count
FROM {{ model }}
GROUP BY {{ columns | join(', ') }}
HAVING COUNT(*) > 1

{% endtest %}
