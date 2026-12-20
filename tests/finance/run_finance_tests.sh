#!/usr/bin/env bash
# Runs the finance integrity tests against a throwaway database.
# Usage: tests/finance/run_finance_tests.sh [mysql client options]
#   e.g. tests/finance/run_finance_tests.sh -uroot -p
# Env: IPE_TEST_DB (default ipe_finance_test) — this database is DROPPED and recreated.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DB="${IPE_TEST_DB:-ipe_finance_test}"
MYSQL=(mysql "$@")

"${MYSQL[@]}" -e "DROP DATABASE IF EXISTS \`$DB\`; CREATE DATABASE \`$DB\`;"
for f in "$ROOT"/sql/schema/01_schema.sql "$ROOT"/sql/finance/0*.sql; do
  case "$f" in *03_financial_queries.sql) continue;; esac
  "${MYSQL[@]}" "$DB" < "$f"
done
"${MYSQL[@]}" --table "$DB" < "$ROOT/tests/finance/test_finance.sql" | tee /tmp/ipe_finance_tests.out
bash "$ROOT/tests/finance/concurrency_reserve_test.sh" "$DB" "$@"
grep -q "ALL PASS" /tmp/ipe_finance_tests.out
