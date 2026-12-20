#!/usr/bin/env bash
# Concurrency test for fund reservations.
# Two sessions try to reserve 60,000 each from a 100,000 wallet at the same
# time. sp_reserve_funds locks the wallet row (SELECT ... FOR UPDATE), so the
# second session waits for the first to commit and is then rejected.
# Expected: exactly one reservation succeeds; total stays 100,000.
# Usage: concurrency_reserve_test.sh <database> [mysql client options]
set -uo pipefail
DB="$1"; shift
MYSQL=(mysql "$@" "$DB")

"${MYSQL[@]}" -e "
  START TRANSACTION;
  CALL sp_register_trader('Race Buyer','race@test.test','RESTAURANT',100000,@t,@w);
  COMMIT;"
TRADER=$("${MYSQL[@]}" -N -e "SELECT trader_id FROM trader WHERE contact='race@test.test'")

# Session A: reserves, then holds the lock for 2 seconds before committing.
"${MYSQL[@]}" -e "START TRANSACTION; CALL sp_reserve_funds($TRADER, 60000); DO SLEEP(2); COMMIT;" \
  >/tmp/ipe_race_a.out 2>&1 &
PID_A=$!
sleep 0.5
# Session B: starts while A holds the lock.
"${MYSQL[@]}" -e "START TRANSACTION; CALL sp_reserve_funds($TRADER, 60000); COMMIT;" \
  >/tmp/ipe_race_b.out 2>&1
B_STATUS=$?
wait $PID_A; A_STATUS=$?

read -r AVAIL RES <<<"$("${MYSQL[@]}" -N -e "SELECT available_balance, reserved_balance FROM wallet WHERE trader_id=$TRADER")"

echo "--- concurrency: two simultaneous 60,000 reservations on a 100,000 wallet"
echo "session A exit=$A_STATUS  session B exit=$B_STATUS ($(tr -d '\n' </tmp/ipe_race_b.out))"
echo "final available=$AVAIL reserved=$RES"
if [ "$A_STATUS" -eq 0 ] && [ "$B_STATUS" -ne 0 ] \
   && grep -q "insufficient available funds" /tmp/ipe_race_b.out \
   && [ "$AVAIL" = "40000.00" ] && [ "$RES" = "60000.00" ]; then
  echo "C01 PASS exactly one reservation succeeded"
else
  echo "C01 FAIL"; exit 1
fi
