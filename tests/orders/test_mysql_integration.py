"""Real MySQL 8 integration and concurrency tests for the IPE Order Engine.

Runs automatically when MySQL credentials are supplied via environment variables:
    IPE_TEST_DB_HOST (default 127.0.0.1)
    IPE_TEST_DB_PORT (default 3306)
    IPE_TEST_DB_USER (required to enable)
    IPE_TEST_DB_PASSWORD (default empty)

Creates a fresh disposable database `ipe_ord_test_<uuid>` per run and drops it
in teardown. Uses git-tracked teammate SQL files from remote branches ONLY in
memory so the current branch stays clean.
"""

from __future__ import annotations

import os
import subprocess
import sys
import unittest
import uuid
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BACKEND_DIR = ROOT / "backend"
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

try:
    import pymysql
    from ipe_backend.config import Settings
    from ipe_backend.db import Database
    from ipe_backend.services import OrderEngineService
    from ipe_backend.validation import ConflictError
except ImportError:
    pymysql = None  # type: ignore[assignment]


DB_USER = os.getenv("IPE_TEST_DB_USER")
SKIP_REASON = None
if pymysql is None:
    SKIP_REASON = "PyMySQL is not installed"
elif not DB_USER:
    SKIP_REASON = "Set IPE_TEST_DB_USER (and optional IPE_TEST_DB_PASSWORD) to run MySQL 8 integration tests"


def _git_show(ref_path: str) -> str:
    result = subprocess.run(
        ["git", "show", ref_path],
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=True,
    )
    return result.stdout


def _exec_sql_script(conn, sql_text: str) -> None:
    """Execute a MySQL script supporting DELIMITER changes."""
    delimiter = ";"
    buffer: list[str] = []
    with conn.cursor() as cur:
        for raw_line in sql_text.splitlines():
            stripped = raw_line.strip()
            if stripped.upper().startswith("DELIMITER "):
                delimiter = stripped.split(None, 1)[1].strip()
                continue
            if not stripped or stripped.startswith("--"):
                continue
            buffer.append(raw_line)
            joined = "\n".join(buffer).rstrip()
            if joined.endswith(delimiter):
                stmt = joined[: -len(delimiter)].strip()
                buffer.clear()
                if stmt:
                    cur.execute(stmt)
        tail = "\n".join(buffer).strip()
        if tail:
            cur.execute(tail)
    conn.commit()


@unittest.skipIf(SKIP_REASON is not None, SKIP_REASON or "")
class MySQLOrderEngineIntegrationTests(unittest.TestCase):
    db_name: str
    settings: "Settings"
    service: "OrderEngineService"

    @classmethod
    def setUpClass(cls) -> None:
        cls.db_name = "ipe_ord_test_" + uuid.uuid4().hex[:12]
        host = os.getenv("IPE_TEST_DB_HOST", "127.0.0.1")
        port = int(os.getenv("IPE_TEST_DB_PORT", "3306"))
        password = os.getenv("IPE_TEST_DB_PASSWORD", "")

        admin = pymysql.connect(host=host, port=port, user=DB_USER, password=password, autocommit=True)
        try:
            with admin.cursor() as cur:
                cur.execute(f"CREATE DATABASE `{cls.db_name}` CHARACTER SET utf8mb4")
        finally:
            admin.close()

        cls.settings = Settings(
            db_host=host,
            db_port=port,
            db_user=DB_USER,
            db_password=password,
            db_name=cls.db_name,
            auto_match_on_place=False,
        )
        db = Database(cls.settings)
        cls.service = OrderEngineService(db)

        # Compatibility shim bridging Hassan's sp_transfer_ownership to Kareem's
        # settle_trade call site `transfer_reserved_stock(lot, buyer, kg)`.
        transfer_shim = """
        DELIMITER //
        CREATE PROCEDURE transfer_reserved_stock(IN p_lot INT, IN p_buyer INT, IN p_kg INT)
        BEGIN
            DECLARE v_new_lot INT UNSIGNED;
            CALL sp_transfer_ownership(p_lot, p_buyer, p_kg, v_new_lot);
        END //
        DELIMITER ;
        """

        scripts = [
            _git_show("origin/feature/schema-finance:sql/schema/01_schema.sql"),
            _git_show("origin/feature/schema-finance:sql/finance/01_wallet_ledger.sql"),
            _git_show("origin/feature/inventory-logistics:sql/inventory/inventory_logistics.sql"),
            transfer_shim,
            (ROOT / "sql/orders/01_order_procedures.sql").read_text(encoding="utf-8"),
            (ROOT / "sql/orders/02_order_views.sql").read_text(encoding="utf-8"),
            (ROOT / "sql/orders/04_order_indexes.sql").read_text(encoding="utf-8"),
            _git_show("origin/feature/trading-interface:sql/settlement/01_settle_trade.sql"),
            _git_show("origin/feature/trading-interface:sql/settlement/02_reconciliation.sql"),
        ]

        conn = db.connect()
        try:
            for script in scripts:
                _exec_sql_script(conn, script)
        finally:
            conn.close()

    @classmethod
    def tearDownClass(cls) -> None:
        host = os.getenv("IPE_TEST_DB_HOST", "127.0.0.1")
        port = int(os.getenv("IPE_TEST_DB_PORT", "3306"))
        password = os.getenv("IPE_TEST_DB_PASSWORD", "")
        admin = pymysql.connect(host=host, port=port, user=DB_USER, password=password, autocommit=True)
        try:
            with admin.cursor() as cur:
                cur.execute(f"DROP DATABASE IF EXISTS `{cls.db_name}`")
        finally:
            admin.close()

    def _reset_market(self):
        with self.service.db.transaction() as conn:
            with conn.cursor() as cur:
                cur.execute("SET FOREIGN_KEY_CHECKS = 0")
                for tbl in (
                    "shipment_event",
                    "shipment",
                    "ledger_entry",
                    "trade",
                    "market_order",
                    "inventory_lot",
                    "wallet",
                    "warehouse",
                    "potato_variety",
                    "trader",
                ):
                    cur.execute(f"TRUNCATE TABLE {tbl}")
                cur.execute("SET FOREIGN_KEY_CHECKS = 1")
                cur.execute("CALL register_trader('Farmer A', 'a@t.test', 'FARMER', 0)")
                cur.execute("CALL register_trader('Buyer B', 'b@t.test', 'RESTAURANT', 50000)")
                cur.execute("CALL register_trader('Buyer C', 'c@t.test', 'RESTAURANT', 50000)")
                cur.execute("INSERT INTO potato_variety (name, quality_specification) VALUES ('Russet', 'A')")
                cur.execute("INSERT INTO warehouse (name, location, capacity_kg) VALUES ('Depot', 'Okara', 5000)")
                cur.execute(
                    "INSERT INTO inventory_lot (owner_id, variety_id, warehouse_id, available_kg, reserved_kg) "
                    "VALUES (1, 1, 1, 500, 0)"
                )

    def _assert_reconciled(self):
        with self.service.db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT * FROM settlement_exceptions")
                rows = list(cur.fetchall())
                self.assertEqual(rows, [], f"Settlement exceptions found: {rows}")

    def test_place_partial_fill_price_improvement_and_cancel(self):
        self._reset_market()
        sell = self.service.place_order(
            {"trader_id": 1, "variety_id": 1, "lot_id": 1, "side": "SELL", "quantity_kg": 500, "limit_price": "80.00"}
        )["order"]
        buy = self.service.place_order(
            {"trader_id": 2, "variety_id": 1, "side": "BUY", "quantity_kg": 200, "limit_price": "85.00"}
        )["order"]

        # Match uses resting sell price 80.00; buyer gets 5 * 200 = 1000.00 refunded!
        res = self.service.match_order(buy["order_id"])
        self.assertEqual(res["matched_kg"], 200)
        self.assertEqual(res["trades"][0]["execution_price"], "80.00")
        self.assertEqual(res["order"]["status"], "FILLED")

        sell_after = self.service.get_order_detail(sell["order_id"])
        self.assertEqual(sell_after["status"], "PARTIALLY_FILLED")
        self.assertEqual(sell_after["remaining_kg"], 300)

        # Cancel remaining 300 kg on partially filled sell
        cancelled = self.service.cancel_order(sell["order_id"], trader_id=1)
        self.assertEqual(cancelled["order"]["status"], "CANCELLED")
        self.assertEqual(cancelled["released_stock_kg"], 300)
        self.assertEqual(cancelled["order"]["remaining_kg"], 300)
        self._assert_reconciled()

    def test_concurrency_two_buyers_last_200kg(self):
        """Proposal Requirement 8: two buyers race for the last 200 kg."""
        self._reset_market()
        sell = self.service.place_order(
            {"trader_id": 1, "variety_id": 1, "lot_id": 1, "side": "SELL", "quantity_kg": 200, "limit_price": "80.00"}
        )["order"]
        buy_b = self.service.place_order(
            {"trader_id": 2, "variety_id": 1, "side": "BUY", "quantity_kg": 200, "limit_price": "80.00"}
        )["order"]
        buy_c = self.service.place_order(
            {"trader_id": 3, "variety_id": 1, "side": "BUY", "quantity_kg": 200, "limit_price": "80.00"}
        )["order"]

        def attempt(buy_id: int):
            try:
                return self.service.match_pair(buy_id, sell["order_id"], 200)
            except ConflictError as exc:
                return {"error": str(exc)}

        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(attempt, [buy_b["order_id"], buy_c["order_id"]]))

        winners = [r for r in results if "trade" in r]
        losers = [r for r in results if "error" in r]
        self.assertEqual(len(winners), 1, f"Expected exactly 1 winner, got {results}")
        self.assertEqual(len(losers), 1)
        self.assertEqual(winners[0]["trade"]["quantity_kg"], 200)

        with self.service.db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT trader_id, available_balance + reserved_balance AS total FROM wallet WHERE trader_id IN (2,3) ORDER BY trader_id")
                totals = {int(r["trader_id"]): Decimal(str(r["total"])) for r in cur.fetchall()}
        self.assertEqual(sorted(totals.values()), [Decimal("34000.00"), Decimal("50000.00")])
        self._assert_reconciled()


if __name__ == "__main__":
    unittest.main()
