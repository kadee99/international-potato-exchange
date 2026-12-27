"""Functional checks for traders, sample data, views and queries (MySQL 8).

Owner: Bilal Ghazi. See tests/README.md for setup.
Each run uses its own temporary ipe_test_<random> database and drops it after.
"""
import os
import subprocess
import sys
import uuid
from pathlib import Path

HERE = Path(__file__).resolve().parent
SQL = HERE.parents[1] / "sql"
TEAM = Path(sys.argv[1]) if len(sys.argv) > 1 else SQL
MYSQL = [os.getenv("IPE_MYSQL", "mysql"), "--no-defaults", "--login-path=ipe-test",
         "--protocol=TCP", "--host=127.0.0.1", "--port=" + os.getenv("IPE_PORT", "3306"),
         "--default-character-set=utf8mb4", "--batch", "--skip-column-names"]
if os.getenv("IPE_USER"):
    MYSQL.append("--user=" + os.environ["IPE_USER"])

DB = "ipe_test_" + uuid.uuid4().hex
TABLES = ["trader", "wallet", "potato_variety", "warehouse", "inventory_lot",
          "market_order", "trade", "ledger_entry", "shipment", "shipment_event"]
results = []


def run(query, db=DB):
    done = subprocess.run(MYSQL + ([db] if db else []), input=query, text=True,
                          encoding="utf-8", capture_output=True, timeout=60)
    if done.returncode:
        raise RuntimeError(done.stderr.strip())
    return done.stdout.strip()


def load(path):
    return run(path.read_text(encoding="utf-8"))


def check(name, actual, expected):
    ok = actual == expected
    results.append(ok)
    print(("PASS  " if ok else "FAIL  ") + name)
    if not ok:
        print(f"      expected: {expected!r}\n      actual:   {actual!r}")


def check_error(name, query, message):
    """The query must fail, and for the expected reason."""
    try:
        actual = "no error, output: " + run(query)
    except RuntimeError as error:
        actual = str(error)
    check(name, message if message in actual else actual, message)


def test_seed():
    for table in TABLES:
        count = int(run(f"SELECT COUNT(*) FROM {table};"))
        check(f"seed: {table} has at least 10 rows ({count})", count >= 10, True)
    check("seed: integrity checks find no problems", load(HERE / "seed_checks.sql"), "")
    # Prove the checks can fail: break one wallet, then roll back
    broken = run("START TRANSACTION; UPDATE wallet SET available_balance = available_balance + 1 "
                 "WHERE trader_id = 6;\n" + (HERE / "seed_checks.sql").read_text(encoding="utf-8")
                 + "\nROLLBACK;")
    check("seed: integrity checks notice a wrong balance", broken, "wallet does not match ledger\t6")
    check_error("seed: loading twice is refused",
                (SQL / "seed/01_seed.sql").read_text(encoding="utf-8"), "Duplicate entry")
    check("seed: refused load changes nothing", run("SELECT COUNT(*) FROM trader;"), "13")


def test_crud():
    new = "START TRANSACTION; CALL create_trader({}, @id); COMMIT; SELECT @id;"
    trader = run(new.format("' Test Kitchen ', 'test@kitchen.example', 'RESTAURANT', 500"))
    check("create: returns the new trader's ID", trader, "14")
    row = f"{trader}\tTest Kitchen\ttest@kitchen.example\tRESTAURANT\t500.00\t0.00"
    check("read: trader and wallet were both created", run(f"CALL get_trader({trader});"), row)
    check("read: unknown ID returns nothing", run("CALL get_trader(9999);"), "")

    check_error("create: duplicate contact is rejected",
                new.format("'Copy', 'test@kitchen.example', 'FARMER', 0"), "Duplicate entry")
    check_error("create: blank name is rejected",
                new.format("'  ', 'a@b.example', 'FARMER', 0"), "Trader name is required")
    check_error("create: missing contact is rejected",
                new.format("'A', NULL, 'FARMER', 0"), "Trader contact is required")
    check_error("create: unknown role is rejected",
                new.format("'A', 'a@b.example', 'BANKER', 0"), "Role must be")
    check_error("create: negative money is rejected",
                new.format("'A', 'a@b.example', 'FARMER', -1"), "Starting money cannot be negative")
    check("create: rejected calls left nothing behind",
          run("SELECT COUNT(*) FROM trader; SELECT COUNT(*) FROM wallet;"), "14\n14")
    run("START TRANSACTION; CALL create_trader('Gone','gone@b.example','FARMER',1,@id); ROLLBACK;")
    check("create: caller can roll it back",
          run("SELECT COUNT(*) FROM trader WHERE contact = 'gone@b.example';"), "0")

    run(f"CALL update_trader({trader}, 'Test Diner', 'new@diner.example', 'WHOLESALER');")
    row = f"{trader}\tTest Diner\tnew@diner.example\tWHOLESALER\t500.00\t0.00"
    check("update: details change, money does not", run(f"CALL get_trader({trader});"), row)
    run(f"CALL update_trader({trader}, 'Test Diner', 'new@diner.example', 'WHOLESALER');")
    check("update: saving the same details is allowed", run(f"CALL get_trader({trader});"), row)
    check_error("update: unknown trader is rejected",
                "CALL update_trader(9999, 'A', 'a@b.example', 'FARMER');", "Trader not found")
    check_error("update: another trader's contact is rejected",
                f"CALL update_trader({trader}, 'A', 'orders@spudbistro.example', 'FARMER');",
                "Duplicate entry")

    check_error("delete: trader with orders is protected", "CALL delete_trader(6);", "Trader has orders")
    run(f"INSERT INTO inventory_lot (owner_id, variety_id, warehouse_id, available_kg) "
        f"VALUES ({trader}, 1, 1, 5);")
    check_error("delete: trader with stock is protected",
                f"CALL delete_trader({trader});", "Trader has stock")
    run(f"DELETE FROM inventory_lot WHERE owner_id = {trader};")
    check_error("delete: unknown trader is rejected", "CALL delete_trader(9999);", "Trader not found")
    run(f"START TRANSACTION; CALL delete_trader({trader}); COMMIT;")
    check("delete: trader and wallet are both gone",
          run(f"SELECT COUNT(*) FROM trader WHERE trader_id = {trader}; "
              f"SELECT COUNT(*) FROM wallet WHERE trader_id = {trader};"), "0\n0")


def test_views():
    # Expected values worked out by hand from the seed file
    check("view: directory shows money, stock and open orders",
          run("SELECT available_balance, reserved_balance, stock_kg, open_orders "
              "FROM trader_directory WHERE trader_id = 12;"), "53600.00\t26400.00\t500\t2")
    check("view: trader with no activity is still listed",
          run("SELECT stock_kg, open_orders FROM trader_directory WHERE trader_id = 13;"), "0\t0")
    check("view: activity totals for a buyer with two trades",
          run("SELECT bought_kg, bought_value, sold_kg FROM trader_activity WHERE trader_id = 6;"),
          "400\t27000.00\t0")
    check("view: every trade appears once in the history",
          run("SELECT COUNT(*), COUNT(DISTINCT trade_id) FROM trade_history;"), "11\t11")
    check("view: total bought equals total sold",
          run("SELECT SUM(bought_value) = SUM(sold_value), SUM(bought_kg) FROM trader_activity;"),
          "1\t3970")


def test_queries():
    output = load(SQL / "traders/03_trader_queries.sql")
    check("query: trader without orders is found", "13\tSwat Seedling Farm\tFARMER" in output, True)
    check("query: Russet best bid and ask", "Russet Burbank\t29.00\t30.00" in output, True)
    check("query: crash shows a 62.5 percent drop", "30.00\t-62.5" in output, True)
    check("query: reseller is found", "Capital Foods Supply\tWHOLESALER" in output, True)
    explain = output.splitlines()[-1].split("\t")
    check("query: contact lookup uses its index", (explain[4], explain[6]), ("const", "contact"))


def main():
    print("MySQL", run("SELECT VERSION();", None))
    run(f"CREATE DATABASE {DB};", None)
    try:
        for path in [TEAM / "schema/01_schema.sql", TEAM / "finance/01_wallet_ledger.sql",
                     SQL / "traders/01_trader_crud.sql", SQL / "traders/02_views.sql",
                     SQL / "seed/01_seed.sql"]:
            load(path)
        test_seed()
        test_views()
        test_queries()
        test_crud()
    finally:
        run(f"DROP DATABASE {DB};", None)
    print(f"{sum(results)} of {len(results)} checks passed")
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
