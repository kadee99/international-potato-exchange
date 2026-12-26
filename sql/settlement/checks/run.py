"""Run real MySQL 8 settlement checks in fresh, uniquely named local databases."""
import os
import subprocess
import sys
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from pathlib import Path

HERE = Path(__file__).resolve().parent
SQL = HERE.parent
TEAM = Path(sys.argv[1]) if len(sys.argv) > 1 else SQL.parent
MYSQL = [os.getenv("IPE_MYSQL", "mysql"), "--no-defaults", "--login-path=ipe-test",
         "--protocol=TCP", "--host=127.0.0.1", "--port=" + os.getenv("IPE_PORT", "3306"),
         "--batch", "--skip-column-names", "--unbuffered", "--connect-timeout=5"]
if os.getenv("IPE_USER"):
    MYSQL.append("--user=" + os.environ["IPE_USER"])


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def run(query, db=None):
    result = subprocess.run(MYSQL + ([db] if db else []), input=query, text=True,
                            capture_output=True, timeout=45)
    if result.returncode:
        raise RuntimeError(result.stderr.strip())
    return result.stdout.strip()


@contextmanager
def fixture():
    files = [TEAM / "schema/01_schema.sql", TEAM / "finance/01_wallet_ledger.sql",
             TEAM / "inventory/inventory_logistics.sql", TEAM / "orders/01_order_procedures.sql",
             SQL / "01_settle_trade.sql", SQL / "02_reconciliation.sql", HERE / "fixture.sql"]
    script = "\n".join(f.read_text(encoding="utf-8") for f in files)
    name = "ipe_test_" + uuid.uuid4().hex
    run(f"CREATE DATABASE {name};")
    try:
        run(script, name)
        yield name
    finally:
        run(f"DROP DATABASE {name};")


def check_report(db):
    rows = run("SELECT * FROM settlement_exceptions;", db)
    require(not rows, f"Reconciliation failed: {rows}")


def test_mismatches(db):
    rows = run((HERE / "report.sql").read_text(encoding="utf-8"), db)
    expected = [
        ("BUY_RESERVE_USD", "1", "880.00", "800.00"),
        ("ORDER_FILL_KG", "1", "4.00", "0.00"),
        ("ORDER_FILL_KG", "2", "4.00", "0.00"),
        ("SELL_RESERVE_KG", "1", "110.00", "100.00"),
        ("TRADE_CREDIT_USD", "1", "29.00", "NULL"),
        ("TRADE_DEBIT_USD", "1", "29.00", "30.00"),
    ]
    require(rows == "\n".join("\t".join(row) for row in expected), rows)
    check_report(db)
    print("PASS: six expected discrepancies detected, no exceptions after rollback")


def buy(db, order, kg):
    try:
        trade = run(f"SET SESSION innodb_lock_wait_timeout=20; "
                    f"CALL settle_trade({order},1,{kg},7.25,@id); SELECT @id;", db)
        require(int(trade) > 0, "No trade ID")
        return order, int(trade)
    except RuntimeError as exc:
        if "ERROR 1644 (45000)" in str(exc) and "Missing or ineligible" in str(exc):
            return order, None
        raise


def race(db, kg):
    run("""
        CALL register_trader('Rival','other@example.test','RESTAURANT',1000);
        CALL reserve_funds(3,800);
        INSERT INTO market_order(trader_id,variety_id,side,limit_price,original_kg,remaining_kg)
        VALUES (3,1,'BUY',8,100,100);
    """, db)
    check_report(db)
    with ThreadPoolExecutor(max_workers=2) as pool:
        # Hold the seller row until both clients are observably blocked on it.
        # Closing this third connection releases its lock even on assertion failure.
        with subprocess.Popen(MYSQL + [db], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              text=True) as gate:
            gate.stdin.write("START TRANSACTION;\nSELECT order_id FROM market_order "
                             "WHERE order_id=1 FOR UPDATE;\n")
            gate.stdin.flush()
            require(gate.stdout.readline().strip() == "1", "Failed to lock the sell order")
            jobs = [pool.submit(buy, db, order, kg) for order in (2, 3)]
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                waiting = run("""
                    SELECT COUNT(DISTINCT w.REQUESTING_THREAD_ID)
                    FROM performance_schema.data_lock_waits w
                    JOIN performance_schema.data_locks l
                      ON l.ENGINE_LOCK_ID=w.REQUESTING_ENGINE_LOCK_ID AND l.ENGINE=w.ENGINE
                    WHERE l.OBJECT_SCHEMA=DATABASE() AND l.OBJECT_NAME='market_order'
                      AND l.INDEX_NAME='PRIMARY' AND l.LOCK_DATA='1';
                """, db)
                if waiting == '2':
                    break
                for job in jobs:
                    if job.done():
                        raise AssertionError(f"Buyer returned before release: {job.result()}")
                time.sleep(0.05)
            else:
                raise AssertionError("Could not observe both waiting buyers")
            gate.stdin.write("ROLLBACK;\n")
            gate.stdin.flush()
        results = dict(job.result() for job in jobs)

    wins = {order: trade for order, trade in results.items() if trade}
    require(len(wins) == len(set(wins.values())) == 100 // kg, results)
    actual = run("SELECT buy_order_id,trade_id FROM trade ORDER BY buy_order_id;", db)
    require(actual == "\n".join(f"{k}\t{v}" for k, v in sorted(wins.items())), actual)
    check_report(db)
    seller = run("""
        SELECT COUNT(*),SUM(quantity_kg),SUM(execution_price*quantity_kg)
        FROM trade WHERE sell_order_id=1;
        SELECT status,remaining_kg FROM market_order WHERE order_id=1;
        SELECT available_balance,reserved_balance FROM wallet WHERE trader_id=2;
        SELECT SUM(available_kg+reserved_kg) FROM inventory_lot;
    """, db)
    require(seller == f"{len(wins)}\t100\t725.00\nFILLED\t0\n725.00\t0.00\n100", seller)
    for order, buyer in [(2, 1), (3, 3)]:
        filled = kg if order in wins else 0
        state = run(f"""
            SELECT status,remaining_kg,available_balance,reserved_balance,
                   (SELECT COALESCE(SUM(available_kg),0) FROM inventory_lot WHERE owner_id={buyer})
            FROM market_order JOIN wallet USING(trader_id)
            WHERE order_id={order} AND trader_id={buyer};
        """, db)
        status = {0: "OPEN", 50: "PARTIALLY_FILLED", 100: "FILLED"}[filled]
        require(state == f"{status}\t{100-filled}\t{200+filled*.75:.2f}\t{800-filled*8:.2f}\t{filled}", state)
    print(f"PASS: two waiting buyers requesting {kg} kg each, {len(wins)} settled")


if __name__ == "__main__":
    print("MySQL", run("SELECT VERSION();"))
    with fixture() as db:
        print(run((HERE / "verify.sql").read_text(encoding="utf-8"), db))
        check_report(db)
    with fixture() as db:
        test_mismatches(db)
    for kg in (100, 50):
        with fixture() as db:
            race(db, kg)
