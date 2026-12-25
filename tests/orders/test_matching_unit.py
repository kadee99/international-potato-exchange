"""Unit tests for deterministic matching, partial fills, and input validation.

Runs with Python stdlib `unittest` — no database or external packages required.
"""

from __future__ import annotations

import sys
import unittest
from datetime import datetime, timedelta
from decimal import Decimal
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parents[2] / "backend"
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from ipe_backend.matching import (
    OrderSnapshot,
    execution_price_for_pair,
    is_compatible_pair,
    plan_matches,
)
from ipe_backend.validation import (
    ValidationError,
    format_utc_iso,
    parse_positive_int,
    parse_price,
    parse_side,
    parse_utc_timestamp,
    parse_variety_id_str,
    price_to_minor_units,
    validate_notional,
)

T0 = datetime(2026, 12, 18, 9, 0, 0)


def make_order(
    order_id: int,
    trader_id: int,
    side: str,
    price: str,
    remaining_kg: int,
    *,
    original_kg: int | None = None,
    variety_id: int = 1,
    status: str = "OPEN",
    offset_sec: int = 0,
    lot_id: int | None = None,
) -> OrderSnapshot:
    if side == "SELL" and lot_id is None:
        lot_id = order_id
    return OrderSnapshot(
        order_id=order_id,
        trader_id=trader_id,
        variety_id=variety_id,
        lot_id=lot_id,
        side=side,
        status=status,
        limit_price=Decimal(price),
        original_kg=original_kg if original_kg is not None else remaining_kg,
        remaining_kg=remaining_kg,
        placed_at=T0 + timedelta(seconds=offset_sec),
    )


class ValidationTests(unittest.TestCase):
    def test_parse_positive_int(self):
        self.assertEqual(parse_positive_int(200, "quantity_kg"), 200)
        self.assertEqual(parse_positive_int("45", "quantity_kg"), 45)
        for bad in (0, -5, 1.5, True, False, "", "abc", None, 2_147_483_648):
            with self.assertRaises(ValidationError):
                parse_positive_int(bad, "quantity_kg")

    def test_parse_price_exact_decimal(self):
        self.assertEqual(parse_price("80"), Decimal("80.00"))
        self.assertEqual(parse_price("7.25"), Decimal("7.25"))
        self.assertEqual(parse_price(30), Decimal("30.00"))
        for bad in ("0", "-10.00", "7.255", 7.25, True, "NaN", "Infinity", "", None):
            with self.assertRaises(ValidationError):
                parse_price(bad, "limit_price")

    def test_price_to_minor_units(self):
        self.assertEqual(price_to_minor_units(Decimal("7.25")), 725)
        self.assertEqual(price_to_minor_units("80.00"), 8000)
        with self.assertRaises(ValueError):
            price_to_minor_units("7.255")

    def test_validate_notional_limit(self):
        self.assertEqual(validate_notional(200, Decimal("80.00")), Decimal("16000.00"))
        with self.assertRaises(ValidationError):
            validate_notional(1_000_000_000, Decimal("100.00"))

    def test_parse_side_and_variety_id(self):
        self.assertEqual(parse_side("buy"), "BUY")
        self.assertEqual(parse_side("SELL"), "SELL")
        with self.assertRaises(ValidationError):
            parse_side("HOLD")
        self.assertEqual(parse_variety_id_str("1"), 1)
        for bad in ("0", "01", "-1", "abc", "2147483648"):
            with self.assertRaises(ValidationError):
                parse_variety_id_str(bad)

    def test_utc_timestamp_parsing_and_formatting(self):
        dt = parse_utc_timestamp("2026-12-20T09:00:00Z", "from")
        self.assertEqual(dt, datetime(2026, 12, 20, 9, 0, 0))
        self.assertEqual(format_utc_iso(dt), "2026-12-20T09:00:00Z")
        with self.assertRaises(ValidationError):
            parse_utc_timestamp("2026-12-20 09:00:00", "from")
        with self.assertRaises(ValidationError):
            parse_utc_timestamp("2026-13-40T00:00:00Z", "from")


class MatchingEngineTests(unittest.TestCase):
    def test_compatible_pair_rules(self):
        buy = make_order(2, trader_id=10, side="BUY", price="85.00", remaining_kg=200, offset_sec=10)
        sell = make_order(1, trader_id=20, side="SELL", price="80.00", remaining_kg=200, offset_sec=0)
        self.assertTrue(is_compatible_pair(buy, sell))

        # Wrong variety
        self.assertFalse(is_compatible_pair(buy, make_order(3, 20, "SELL", "80.00", 200, variety_id=2)))
        # Self-trade
        self.assertFalse(is_compatible_pair(buy, make_order(4, 10, "SELL", "80.00", 200)))
        # Non-crossing prices
        self.assertFalse(is_compatible_pair(buy, make_order(5, 20, "SELL", "86.00", 200)))
        # Cancelled / filled status
        self.assertFalse(is_compatible_pair(buy, make_order(6, 20, "SELL", "80.00", 200, status="CANCELLED")))
        self.assertFalse(is_compatible_pair(buy, make_order(7, 20, "SELL", "80.00", 0, original_kg=200, status="FILLED")))

    def test_resting_order_sets_execution_price(self):
        # Resting SELL @ 80, incoming BUY @ 85 -> executes at 80 (price improvement for buyer)
        sell_first = make_order(1, 20, "SELL", "80.00", 200, offset_sec=0)
        buy_later = make_order(2, 10, "BUY", "85.00", 200, offset_sec=5)
        price, maker = execution_price_for_pair(buy_later, sell_first)
        self.assertEqual((price, maker), (Decimal("80.00"), "SELL"))

        # Resting BUY @ 85, incoming SELL @ 80 -> executes at 85 (price improvement for seller)
        buy_first = make_order(10, 10, "BUY", "85.00", 200, offset_sec=0)
        sell_later = make_order(11, 20, "SELL", "80.00", 200, offset_sec=5)
        price, maker = execution_price_for_pair(buy_first, sell_later)
        self.assertEqual((price, maker), (Decimal("85.00"), "BUY"))

        # Same timestamp tie-break by lower order_id
        sell_tie = make_order(3, 20, "SELL", "75.00", 100, offset_sec=0)
        buy_tie = make_order(4, 10, "BUY", "90.00", 100, offset_sec=0)
        self.assertEqual(execution_price_for_pair(buy_tie, sell_tie), (Decimal("75.00"), "SELL"))

    def test_price_time_priority_and_multi_order_sweep(self):
        incoming_buy = make_order(100, 99, "BUY", "82.00", 400, offset_sec=60)
        sells = [
            make_order(1, 1, "SELL", "80.00", 150, offset_sec=20),  # later at 80
            make_order(2, 2, "SELL", "78.00", 100, offset_sec=30),  # best price!
            make_order(3, 3, "SELL", "80.00", 200, offset_sec=10),  # earlier at 80
            make_order(4, 4, "SELL", "85.00", 500, offset_sec=1),   # too expensive
            make_order(5, 99, "SELL", "70.00", 100, offset_sec=1),  # self-trade excluded
        ]
        matches = plan_matches(incoming_buy, sells)
        self.assertEqual(len(matches), 3)
        # 1st: order 2 (100 kg @ 78)
        self.assertEqual((matches[0].sell_order_id, matches[0].quantity_kg, matches[0].execution_price), (2, 100, Decimal("78.00")))
        # 2nd: order 3 (200 kg @ 80, earlier than order 1)
        self.assertEqual((matches[1].sell_order_id, matches[1].quantity_kg, matches[1].execution_price), (3, 200, Decimal("80.00")))
        # 3rd: order 1 (100 kg partial fill @ 80, leaving 50 kg on order 1)
        self.assertEqual((matches[2].sell_order_id, matches[2].quantity_kg, matches[2].execution_price), (1, 100, Decimal("80.00")))

    def test_sell_matches_highest_bid_first(self):
        incoming_sell = make_order(200, 50, "SELL", "50.00", 300, offset_sec=60)
        buys = [
            make_order(10, 1, "BUY", "55.00", 200, offset_sec=5),
            make_order(11, 2, "BUY", "60.00", 120, offset_sec=15),  # best bid
            make_order(12, 3, "BUY", "55.00", 150, offset_sec=1),   # earlier at 55
            make_order(13, 4, "BUY", "49.00", 500, offset_sec=0),   # below sell limit
        ]
        matches = plan_matches(incoming_sell, buys)
        self.assertEqual(len(matches), 3)
        self.assertEqual((matches[0].buy_order_id, matches[0].quantity_kg, matches[0].execution_price), (11, 120, Decimal("60.00")))
        self.assertEqual((matches[1].buy_order_id, matches[1].quantity_kg, matches[1].execution_price), (12, 150, Decimal("55.00")))
        self.assertEqual((matches[2].buy_order_id, matches[2].quantity_kg, matches[2].execution_price), (10, 30, Decimal("55.00")))

    def test_great_spud_crash_scenario(self):
        # Step 1: Farmer lists 500 kg @ Rs 80
        sell_80 = make_order(1, 1, "SELL", "80.00", 500, offset_sec=0)
        # Step 2: Restaurant buys 200 kg @ Rs 80 -> 200 kg @ 80 trade, 300 kg remaining
        buy_200 = make_order(2, 6, "BUY", "80.00", 200, offset_sec=10)
        first = plan_matches(buy_200, [sell_80])
        self.assertEqual(len(first), 1)
        self.assertEqual(first[0].quantity_kg, 200)
        self.assertEqual(first[0].execution_price, Decimal("80.00"))
        self.assertEqual(sell_80.remaining_kg - first[0].quantity_kg, 300)

        # Step 3: Another seller lists 500 kg @ Rs 30 (lower offer sits on book)
        sell_30 = make_order(3, 5, "SELL", "30.00", 500, offset_sec=20)
        sell_80_rem = make_order(1, 1, "SELL", "80.00", 300, original_kg=500, status="PARTIALLY_FILLED", offset_sec=0)

        # Step 4: Buyer purchases 500 kg at Rs 30 -> matches sell_30 only, price drops 62.5%
        buy_500 = make_order(4, 10, "BUY", "30.00", 500, offset_sec=30)
        second = plan_matches(buy_500, [sell_80_rem, sell_30])
        self.assertEqual(len(second), 1)
        self.assertEqual(second[0].sell_order_id, 3)
        self.assertEqual(second[0].execution_price, Decimal("30.00"))
        drop_pct = (Decimal("80.00") - second[0].execution_price) * 100 / Decimal("80.00")
        self.assertEqual(drop_pct, Decimal("62.5"))


if __name__ == "__main__":
    unittest.main()
