# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Fixed
- `04_grants.sql`: grant READ together with WRITE on landing stages to `AR_LANDING_RW` (Snowflake error 003511, privilege order violation).
- `phase1_checks.sql` C09: count access roles with `STARTSWITH` (Snowflake `LIKE` has no default escape character, so `'AR\\_%'` matched nothing).

### Added
- Phase 1, core platform: preflight check, functional roles and hierarchy, four XSMALL warehouses under a monthly resource monitor, four databases with managed-access schemas, per-schema access roles (database roles) with future grants, RAW tables with load-metadata columns, landing stage and CSV file format, tag-based PII masking and region row access policy, service users (key pair) and demo users.
- `scripts/install.sh` and `scripts/teardown.sh`.
- `tests/sql/phase1_checks.sql`: 20 checks on objects, grants and what each role can see.
- `docs/roles.md`: role and access model.
