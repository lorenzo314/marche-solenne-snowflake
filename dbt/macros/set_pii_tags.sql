{#
    Tags personal-data columns with SOLENNE_ADMIN.GOVERNANCE.PII. The tag
    carries one masking policy per data type (setup/06_governance.sql), so a
    tagged column is masked for every role that is not cleared for it.

    Used as a post-hook:  {{ set_pii_tags({'birth_date': 'birth_date'}) }}
    Setting a tag that is already there is a no-op, so it runs on every build.
#}
{% macro set_pii_tags(columns) -%}
    ALTER TABLE {{ this }} MODIFY
    {%- for column, value in columns.items() %}
        COLUMN {{ column }} SET TAG solenne_admin.governance.pii = '{{ value }}'{{ "," if not loop.last }}
    {%- endfor %}
{%- endmacro %}
