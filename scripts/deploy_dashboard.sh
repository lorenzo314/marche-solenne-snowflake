#!/usr/bin/env bash
# =============================================================================
# scripts/deploy_dashboard.sh
# Deploys (or redeploys) the Streamlit dashboard in dashboard/ as
# SOLENNE_APPS.DASHBOARDS.SOLENNE_DASHBOARD, owned by SOLENNE_DASHBOARD_OWNER.
#
# Usage:
#   scripts/deploy_dashboard.sh -c <connection>
#
#   <connection>  Snowflake CLI connection of the installer (Snowflake CLI 3.15
#                 or later, for container-runtime apps).
#
# Two steps, always together: `snow streamlit deploy` (snowflake.yml has no
# setting for artifact repositories), then ALTER STREAMLIT attaches Snowflake's
# shared PyPI repository, from which the container runtime installs
# dashboard/pyproject.toml. Attaching it restarts the app: the first page load
# after a deploy takes a few minutes. Check: SHOW STREAMLITS, column
# artifact_repositories (DESCRIBE STREAMLIT does not show it).
# =============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="solenne_apps.dashboards.solenne_dashboard"
OWNER_ROLE="solenne_dashboard_owner"

connection=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -c|--connection) connection="${2:-}"; shift 2 ;;
    -h|--help) sed -n '3,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done
[[ -n "${connection}" ]] || { echo "Missing -c <connection>." >&2; exit 1; }

snow streamlit deploy --connection "${connection}" --role "${OWNER_ROLE}" \
  --project "${REPO_ROOT}/dashboard" --replace

snow sql --connection "${connection}" --role "${OWNER_ROLE}" --query \
  "ALTER STREAMLIT ${APP} SET ARTIFACT_REPOSITORIES = (snowflake.snowpark.pypi_shared_repository)" \
  > /dev/null

echo "Dashboard deployed. Open it from Snowsight (Projects > Streamlit) or the URL above;"
echo "the first load installs its packages and takes a few minutes."
