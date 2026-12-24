#!/usr/bin/env bash
# =============================================================================
# scripts/install.sh
# Installs the Marché Solenne platform on a Snowflake account by running the
# numbered files in setup/ with the Snowflake CLI, in order, then deploys the
# dbt project in dbt/ and builds it once.
#
# Usage:
#   scripts/install.sh -c <connection>
#
#   <connection>  a Snowflake CLI connection (see `snow connection list`) whose
#                 user has the ACCOUNTADMIN role. Snowflake CLI 3.15 or later.
#
# Environment:
#   SOLENNE_DEMO_PASSWORD  password for the four demo users. If unset, you are
#                          prompted for it. It is passed to Snowflake only and
#                          never written to disk.
#
# Safe to run again: every setup file is idempotent.
# =============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SETUP_DIR="${REPO_ROOT}/setup"
KEYS_DIR="${REPO_ROOT}/.keys"
DBT_DIR="${REPO_ROOT}/dbt"

# dbt project object and its pinned dbt Core version (must be listed by
# SELECT SYSTEM$SUPPORTED_DBT_VERSIONS(); keep in line with dbt_project.yml).
DBT_PROJECT="solenne_dbt"
DBT_VERSION="1.11.11"

# Files run by this script, in order, before the dbt deployment.
# 11_dbt_tasks.sql, 12_dashboard.sql and 13_monitoring.sql run after it;
# 99_teardown.sql is never run from here.
SETUP_FILES=(
  00_preflight.sql
  01_roles.sql
  02_warehouses.sql
  03_databases.sql
  04_grants.sql
  05_raw_tables.sql
  06_governance.sql
  07_users.sql
  08_ingestion.sql
  09_seed_history.sql
  10_tasks.sql
)

usage() {
  sed -n '3,19p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

connection=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -c|--connection) connection="${2:-}"; shift 2 ;;
    -h|--help) usage 0 ;;
    *) echo "Unknown argument: $1" >&2; usage 1 ;;
  esac
done
[[ -n "${connection}" ]] || { echo "Missing -c <connection>." >&2; usage 1; }

for tool in snow openssl; do
  command -v "${tool}" >/dev/null 2>&1 || {
    echo "'${tool}' is required but was not found in PATH." >&2
    exit 1
  }
done
# Snowflake CLI 3.15 needs this flag for --dbt-version; later versions ignore it.
export SNOWFLAKE_CLI_FEATURES_ENABLE_DBT_VERSION=true
snow dbt deploy --help 2>&1 | grep -e '--dbt-version' >/dev/null || {
  echo "This Snowflake CLI has no 'snow dbt deploy --dbt-version': version 3.15 or later is required." >&2
  exit 1
}

# --- Service user key pairs -----------------------------------------------------
# One RSA key pair per service user, created once and kept in .keys/
# (git-ignored). The public key goes to Snowflake; the private key stays here
# for any external tool that signs in as that user. Unencrypted for demo
# convenience: in production, encrypt it or keep it in a secrets manager.
make_key_pair() {
  local name="$1"
  local private_key="${KEYS_DIR}/${name}_rsa_key.p8"
  local public_key="${KEYS_DIR}/${name}_rsa_key.pub"
  if [[ ! -f "${private_key}" ]]; then
    mkdir -p "${KEYS_DIR}"
    chmod 700 "${KEYS_DIR}"
    openssl genrsa 2048 2>/dev/null \
      | openssl pkcs8 -topk8 -inform PEM -out "${private_key}" -nocrypt
    chmod 600 "${private_key}"
    openssl rsa -in "${private_key}" -pubout -out "${public_key}" 2>/dev/null
    echo "Created key pair for ${name} in .keys/" >&2
  fi
  # Snowflake expects the key body only: no BEGIN/END lines, no line breaks.
  grep -v -- '-----' "${public_key}" | tr -d '\n'
}

loader_public_key="$(make_key_pair svc_loader)"
dbt_public_key="$(make_key_pair svc_dbt)"

# --- Demo password ----------------------------------------------------------------
demo_password="${SOLENNE_DEMO_PASSWORD:-}"
if [[ -z "${demo_password}" ]]; then
  read -r -s -p "Password for the demo users (min. 14 characters): " demo_password
  echo
  read -r -s -p "Same password again: " demo_password_check
  echo
  [[ "${demo_password}" == "${demo_password_check}" ]] || {
    echo "The passwords do not match." >&2
    exit 1
  }
fi
if (( ${#demo_password} < 14 )); then
  echo "The demo password must have at least 14 characters." >&2
  exit 1
fi
# The password is inserted into a SQL string literal: refuse characters that
# would break it.
# shellcheck disable=SC1003  # a single backslash, on purpose
backslash='\'
if [[ "${demo_password}" == *"'"* || "${demo_password}" == *"${backslash}"* ]]; then
  echo "The demo password must not contain ' or \\." >&2
  exit 1
fi

# --- Run the setup files ------------------------------------------------------------
for file in "${SETUP_FILES[@]}"; do
  echo "==> ${file}"
  variables=()
  output=/dev/null
  case "${file}" in
    07_users.sql)
      variables=(
        --variable "demo_password=${demo_password}"
        --variable "loader_public_key=${loader_public_key}"
        --variable "dbt_public_key=${dbt_public_key}"
      )
      ;;
    08_ingestion.sql)
      variables=(--variable "repo_root=${REPO_ROOT}")
      ;;
    09_seed_history.sql)
      echo "    First run: generates and loads the history since January 2024 (a few minutes)."
      output=/dev/stdout  # show the row counts
      ;;
  esac
  # ${variables[@]+...}: an empty array is fine even with `set -u` on old bash.
  snow sql --connection "${connection}" --filename "${SETUP_DIR}/${file}" \
    ${variables[@]+"${variables[@]}"} > "${output}"
done

# --- dbt ----------------------------------------------------------------------------
# The project object is created by SOLENNE_TRANSFORMER, which then owns it and
# the models it builds. Deploying again replaces its live version.
dbt_options=(
  --connection "${connection}"
  --role solenne_transformer
  --warehouse solenne_transform_wh
  --database solenne_admin
  --schema ops
)

echo "==> dbt deploy ${DBT_PROJECT} (dbt Core ${DBT_VERSION})"
snow dbt deploy "${dbt_options[@]}" \
  --source "${DBT_DIR}" \
  --profiles-dir "${DBT_DIR}" \
  --default-target prod \
  --dbt-version "${DBT_VERSION}" \
  "${DBT_PROJECT}"

echo "==> dbt build (first run: builds every model and runs every test)"
snow dbt execute "${dbt_options[@]}" "${DBT_PROJECT}" build

# Then dbt runs by itself after every RAW load (task graph owned by the
# transformer, triggered by the loader's load log).
echo "==> 11_dbt_tasks.sql"
snow sql --connection "${connection}" --filename "${SETUP_DIR}/11_dbt_tasks.sql" > /dev/null

# Dashboard infrastructure: compute pool, caller grants.
echo "==> 12_dashboard.sql"
snow sql --connection "${connection}" --filename "${SETUP_DIR}/12_dashboard.sql" > /dev/null

# Monitoring: cost and usage views.
echo "==> 13_monitoring.sql"
snow sql --connection "${connection}" --filename "${SETUP_DIR}/13_monitoring.sql" > /dev/null

echo "==> Streamlit dashboard"
"${REPO_ROOT}/scripts/deploy_dashboard.sh" --connection "${connection}"

cat <<EOF

Installation complete.

Next steps:
  1. Check the result (the last table must show PASS on every line):
       snow sql -c ${connection} -f tests/sql/phase1_checks.sql
       snow sql -c ${connection} -f tests/sql/phase2_checks.sql
       snow sql -c ${connection} -f tests/sql/phase3_checks.sql
       snow sql -c ${connection} -f tests/sql/phase4_checks.sql
       snow sql -c ${connection} -f tests/sql/phase5_checks.sql
     phase5_checks.sql reads usage history, hours late: its last checks
     (M09-M11, M15) pass the day after the install.
  2. Sign in to Snowsight as DEMO_ANALYST, DEMO_MANAGER_LYON, DEMO_MANAGER_PACA
     or DEMO_DATA_SCIENTIST with the demo password, and open the dashboard
     (Projects > Streamlit > Marché Solenne – sales): each user sees only the
     regions their role allows.
  3. To remove everything: scripts/teardown.sh -c ${connection}
EOF
