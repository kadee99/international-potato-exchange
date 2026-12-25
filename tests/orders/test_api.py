"""Flask API contract tests using an in-memory stub service (no live DB required).

Verifies HTTP status codes, JSON shapes, error mapping, and exact compatibility
with Kareem's GET /api/markets/{varietyId}/trades contract.
"""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parents[2] / "backend"
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from ipe_backend import create_app
from ipe_backend.validation import ConflictError, NotFoundError, ValidationError


class FakeOrderService:
    def __init__(self) -> None:
        self.last_call = None

    def health_check(self):
        return {"status": "ok", "procedures": ["apply_order_fill", "place_buy_order"]}

    def list_varieties(self):
        return [{"variety_id": 1, "name": "Russet Burbank", "quality_specification": "Grade A"}]

    def list_traders(self):
        return [{"trader_id": 1, "name": "Rana Farms", "role": "FARMER", "available_balance": "20000.00", "reserved_balance": "0.00"}]

    def list_orders(self, **kwargs):
        self.last_call = ("list_orders", kwargs)
        return [{"order_id": 1, "side": "SELL", "status": "OPEN", "remaining_kg": 300}]

    def get_order_detail(self, order_id: int):
        if order_id == 999:
            raise NotFoundError(f"Order {order_id} not found")
        return {"order_id": order_id, "side": "BUY", "status": "PARTIALLY_FILLED", "filled_kg": 200, "remaining_kg": 100, "fills": []}

    def place_order(self, payload: dict):
        if payload.get("side") == "BUY" and payload.get("lot_id") is not None:
            raise ValidationError("BUY orders must leave lot_id null")
        if payload.get("quantity_kg") == 999999:
            raise ConflictError("Not enough money in wallet")
        self.last_call = ("place_order", payload)
        return {
            "order": {"order_id": 42, "status": "PARTIALLY_FILLED", "remaining_kg": 300},
            "trades": [{"trade_id": 7, "quantity_kg": 200, "execution_price": "80.00"}],
            "matched_kg": 200,
        }

    def preview_matches(self, order_id: int):
        return {"order_id": order_id, "remaining_kg": 300, "planned_matched_kg": 200, "matches": []}

    def match_order(self, order_id: int):
        return {"order": {"order_id": order_id, "status": "FILLED", "remaining_kg": 0}, "trades": [], "matched_kg": 0}

    def match_pair(self, buy_order_id: int, sell_order_id: int, quantity_kg=None):
        if buy_order_id == sell_order_id:
            raise ValidationError("buy_order_id and sell_order_id must be distinct")
        return {"trade": {"trade_id": 9, "quantity_kg": quantity_kg or 100, "execution_price": "7.25"}, "maker_side": "SELL"}

    def cancel_order(self, order_id: int, trader_id=None):
        if order_id == 5:
            raise ConflictError("Only OPEN or PARTIALLY_FILLED orders can be cancelled")
        self.last_call = ("cancel_order", order_id, trader_id)
        return {"order": {"order_id": order_id, "status": "CANCELLED"}, "released_funds": "8000.00", "released_stock_kg": 0}

    def get_order_book(self, variety_id: int):
        if variety_id == 99:
            raise NotFoundError("Variety 99 not found")
        return {"variety_id": variety_id, "best_bid": "78.00", "best_ask": "80.00", "spread": "2.00", "bids": [], "asks": [], "depth": {"bids": [], "asks": []}}

    def get_market_trades(self, variety_id: int, dt_from=None, dt_to=None):
        self.last_call = ("get_market_trades", variety_id, dt_from, dt_to)
        if variety_id == 2:
            return []
        return [
            {
                "id": "1",
                "sequence": 1,
                "varietyId": str(variety_id),
                "executedAt": "2026-12-20T09:00:00Z",
                "priceMinor": 725,
                "quantityKg": 40,
            }
        ]

    def get_market_summary(self, variety_id: int):
        return {"variety_id": variety_id, "last_price": "30.00", "best_ask": "30.00", "volume_kg": 700}


class ApiContractTests(unittest.TestCase):
    def setUp(self):
        self.fake = FakeOrderService()
        app = create_app(service=self.fake)
        app.config["TESTING"] = True
        self.client = app.test_client()

    def test_health_and_catalog_routes(self):
        resp = self.client.get("/api/health")
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(resp.get_json()["status"], "ok")
        self.assertEqual(self.client.get("/api/varieties").status_code, 200)
        self.assertEqual(self.client.get("/api/traders").status_code, 200)

    def test_place_order_success_and_errors(self):
        ok = self.client.post(
            "/api/orders",
            json={"trader_id": 6, "variety_id": 1, "side": "BUY", "quantity_kg": 500, "limit_price": "80.00"},
        )
        self.assertEqual(ok.status_code, 201)
        self.assertEqual(ok.get_json()["matched_kg"], 200)

        bad_json = self.client.post("/api/orders", data="not-json", content_type="application/json")
        self.assertEqual(bad_json.status_code, 400)

        bad_lot = self.client.post(
            "/api/orders",
            json={"trader_id": 6, "variety_id": 1, "side": "BUY", "lot_id": 1, "quantity_kg": 100, "limit_price": "80.00"},
        )
        self.assertEqual(bad_lot.status_code, 400)

        insufficient = self.client.post(
            "/api/orders",
            json={"trader_id": 6, "variety_id": 1, "side": "BUY", "quantity_kg": 999999, "limit_price": "80.00"},
        )
        self.assertEqual(insufficient.status_code, 409)

    def test_order_detail_and_cancel(self):
        self.assertEqual(self.client.get("/api/orders/1").status_code, 200)
        self.assertEqual(self.client.get("/api/orders/999").status_code, 404)

        cancel_ok = self.client.post("/api/orders/10/cancel", json={"trader_id": 6})
        self.assertEqual(cancel_ok.status_code, 200)
        self.assertEqual(cancel_ok.get_json()["released_funds"], "8000.00")
        self.assertEqual(self.fake.last_call, ("cancel_order", 10, 6))

        cancel_conflict = self.client.post("/api/orders/5/cancel")
        self.assertEqual(cancel_conflict.status_code, 409)

    def test_match_pair_validation(self):
        resp = self.client.post("/api/orders/match-pair", json={"buy_order_id": 2, "sell_order_id": 1, "quantity_kg": 40})
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(resp.get_json()["trade"]["execution_price"], "7.25")

        same = self.client.post("/api/orders/match-pair", json={"buy_order_id": 2, "sell_order_id": 2})
        self.assertEqual(same.status_code, 400)

    def test_market_trades_exact_contract(self):
        resp = self.client.get("/api/markets/1/trades?from=2026-12-20T00:00:00Z&to=2026-12-21T00:00:00Z")
        self.assertEqual(resp.status_code, 200)
        rows = resp.get_json()
        self.assertEqual(
            rows,
            [
                {
                    "id": "1",
                    "sequence": 1,
                    "varietyId": "1",
                    "executedAt": "2026-12-20T09:00:00Z",
                    "priceMinor": 725,
                    "quantityKg": 40,
                }
            ],
        )

        empty = self.client.get("/api/markets/2/trades?from=2026-12-20T00:00:00Z&to=2026-12-21T00:00:00Z")
        self.assertEqual(empty.status_code, 200)
        self.assertEqual(empty.get_json(), [])

        bad_range = self.client.get("/api/markets/1/trades?from=2026-12-21T00:00:00Z&to=2026-12-20T00:00:00Z")
        self.assertEqual(bad_range.status_code, 400)

        bad_id = self.client.get("/api/markets/01/trades")
        self.assertEqual(bad_id.status_code, 400)

    def test_orderbook_and_summary(self):
        self.assertEqual(self.client.get("/api/markets/1/orderbook").status_code, 200)
        self.assertEqual(self.client.get("/api/markets/99/orderbook").status_code, 404)
        self.assertEqual(self.client.get("/api/markets/1/summary").status_code, 200)

    def test_list_orders_negative_offset_rejected(self):
        self.assertEqual(self.client.get("/api/orders?offset=-1").status_code, 400)
        self.assertEqual(self.client.get("/api/traders/1/orders?limit=0").status_code, 400)


if __name__ == "__main__":
    unittest.main()
