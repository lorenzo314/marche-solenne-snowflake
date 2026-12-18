{#
    By default dbt prefixes custom schemas with the target schema
    (STAGING_CORE, STAGING_MARTS...). This platform has one environment and
    fixed schemas created by setup/03_databases.sql, so +schema is used as
    written: models land in STAGING, CORE or MARTS exactly.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
