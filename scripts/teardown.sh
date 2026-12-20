#!/usr/bin/env bash
# =============================================================================
# scripts/teardown.sh
# Removes everything the repository created (runs setup/99_teardown.sql).
#
# Usage:
#   scripts/teardown.sh -c <connection> [--yes]
#
#   <connection>  Snowflake CLI connection whose user has ACCOUNTADMIN.
#   --yes         do not ask for confirmation.
# =============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

connection=""
assume_yes=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    -c|--connection) connection="${2:-}"; shift 2 ;;
    -y|--yes) assume_yes=true; shift ;;
    -h|--help) sed -n '3,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done
[[ -n "${connection}" ]] || { echo "Missing -c <connection>." >&2; exit 1; }

if [[ "${assume_yes}" != true ]]; then
  echo "This drops the SOLENNE_* databases (and their data), warehouses,"
  echo "resource monitor, compute pool, PyPI integration, roles, and the"
  echo "DEMO_* and SVC_* users."
  read -r -p "Type 'teardown' to continue: " answer
  [[ "${answer}" == "teardown" ]] || { echo "Cancelled."; exit 1; }
fi

snow sql --connection "${connection}" --filename "${REPO_ROOT}/setup/99_teardown.sql"

echo
echo "Done. The last seven results must all be 0."
echo "The service user keys in .keys/ were kept; delete the folder if you no longer need them."
