"""Database service layer for orders, matching, cancellation, and market reads."""

from __future__ import annotations

from datetime import datetime
from decimal import Decimal
from typing import Any, Optional

import pymysql

from .db import TRANSIENT_DB_ERRORS, Database, map_mysql_error
from .matching import OrderSnapshot, PlannedMatch, execution_price_for_pair, plan_matches
from .validation import (
    ConflictError,
    NotFoundError,
    ValidationError,
    decimal_str,
    format_utc_iso,
    parse_positive_int,
    parse_price,
    parse_side,
    parse_status,
    price_to_minor_units,
    validate_notional,
)


def _row_to_snapshot(row: dict[str, Any]) -> OrderSnapshot:
    return OrderSnapshot(
        order_id=int(row["order_id"]),
        trader_id=int(row["trader_id"]),
        variety_id=int(row["variety_id"]),
        lot_id=int(row["lot_id"]) if row.get("lot_id") is not None else None,
        side=str(row["side"]),
        status=str(row["status"]),
        limit_price=Decimal(str(row["limit_price"])),
        original_kg=int(row["original_kg"]),
        remaining_kg=int(row["remaining_kg"]),
        placed_at=row["placed_at"],
    )


def _serialize_order(row: dict[str, Any]) -> dict[str, Any]:
    remaining = int(row["remaining_kg"])
    original = int(row["original_kg"])
    limit_price = Decimal(str(row["limit_price"]))
    status = str(row["status"])
    filled_kg = int(row.get("filled_kg", original - remaining))
    reserved_funds = (
        (Decimal(remaining) * limit_price).quantize(Decimal("0.01"))
        if row["side"] == "BUY" and status in ("OPEN", "PARTIALLY_FILLED")
        else Decimal("0.00")
    )
    reserved_stock = (
        remaining
        if row["side"] == "SELL" and status in ("OPEN", "PARTIALLY_FILLED")
        else 0
    )
    return {
        "order_id": int(row["order_id"]),
        "trader_id": int(row["trader_id"]),
        "trader_name": row.get("trader_name"),
        "variety_id": int(row["variety_id"]),
        "variety_name": row.get("variety_name"),
        "lot_id": int(row["lot_id"]) if row.get("lot_id") is not None else None,
        "side": str(row["side"]),
        "status": status,
        "limit_price": decimal_str(limit_price),
        "price_minor": price_to_minor_units(limit_price),
        "original_kg": original,
        "remaining_kg": remaining,
        "filled_kg": filled_kg,
        "cancelled_kg": remaining if status == "CANCELLED" else 0,
        "reserved_funds": decimal_str(reserved_funds),
        "reserved_stock_kg": reserved_stock,
        "placed_at": format_utc_iso(row["placed_at"]),
    }


def _serialize_trade_contract(row: dict[str, Any]) -> dict[str, Any]:
    """Exact payload required by sql/settlement/CONTRACT.md and session-report.mjs."""
    trade_id = int(row["trade_id"])
    price = Decimal(str(row["execution_price"]))
    return {
        "id": str(trade_id),
        "sequence": trade_id,
        "varietyId": str(int(row["variety_id"])),
        "executedAt": format_utc_iso(row["executed_at"]),
        "priceMinor": price_to_minor_units(price),
        "quantityKg": int(row["quantity_kg"]),
    }


def _serialize_trade_detail(row: dict[str, Any]) -> dict[str, Any]:
    price = Decimal(str(row["execution_price"]))
    qty = int(row["quantity_kg"])
    return {
        "trade_id": int(row["trade_id"]),
        "buy_order_id": int(row["buy_order_id"]),
        "sell_order_id": int(row["sell_order_id"]),
        "variety_id": int(row["variety_id"]),
        "quantity_kg": qty,
        "execution_price": decimal_str(price),
        "price_minor": price_to_minor_units(price),
        "trade_value": decimal_str((price * Decimal(qty)).quantize(Decimal("0.01"))),
        "executed_at": format_utc_iso(row["executed_at"]),
    }


class OrderEngineService:
    """Coordinates SQL order procedures, matching, and Kareem's settle_trade."""

    def __init__(self, db: Database) -> None:
        self.db = db

    def health_check(self) -> dict[str, Any]:
        with self.db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT 1 AS ok, VERSION() AS mysql_version, @@session.time_zone AS tz")
                row = cur.fetchone()
                cur.execute(
                    """
                    SELECT ROUTINE_NAME AS routine_name
                    FROM information_schema.routines
                    WHERE ROUTINE_SCHEMA = DATABASE()
                      AND ROUTINE_TYPE = 'PROCEDURE'
                      AND ROUTINE_NAME IN (
                          'place_buy_order', 'place_sell_order', 'cancel_order',
                          'apply_order_fill', 'find_compatible_matches',
                          'reserve_funds', 'release_funds', 'settle_trade'
                      )
                    ORDER BY ROUTINE_NAME
                    """
                )
                procs = [r["routine_name"] for r in cur.fetchall()]
        return {
            "status": "ok",
            "database": self.db.settings.db_name,
            "mysql_version": row["mysql_version"],
            "session_time_zone": row["tz"],
            "procedures": procs,
        }

    def list_varieties(self) -> list[dict[str, Any]]:
        with self.db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT variety_id, name, quality_specification "
                    "FROM potato_variety ORDER BY variety_id"
                )
                return list(cur.fetchall())

    def list_traders(self) -> list[dict[str, Any]]:
        with self.db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    SELECT t.trader_id, t.name, t.contact, t.role,
                           w.available_balance, w.reserved_balance
                    FROM trader t
                    LEFT JOIN wallet w ON w.trader_id = t.trader_id
                    ORDER BY t.trader_id
                    """
                )
                rows = cur.fetchall()
        result = []
        for r in rows:
            result.append(
                {
                    "trader_id": int(r["trader_id"]),
                    "name": r["name"],
                    "contact": r["contact"],
                    "role": r["role"],
                    "available_balance": decimal_str(r["available_balance"]),
                    "reserved_balance": decimal_str(r["reserved_balance"]),
                }
            )
        return result

    def list_orders(
        self,
        *,
        variety_id: Optional[int] = None,
        trader_id: Optional[int] = None,
        side: Optional[str] = None,
        status: Optional[str] = None,
        limit: int = 100,
        offset: int = 0,
    ) -> list[dict[str, Any]]:
        clauses = ["1 = 1"]
        params: list[Any] = []
        if variety_id is not None:
            clauses.append("o.variety_id = %s")
            params.append(variety_id)
        if trader_id is not None:
            clauses.append("o.trader_id = %s")
            params.append(trader_id)
        if side is not None:
            clauses.append("o.side = %s")
            params.append(parse_side(side))
        if status is not None:
            clauses.append("o.status = %s")
            params.append(parse_status(status))
        params.extend([limit, offset])

        sql = f"""
            SELECT o.*, t.name AS trader_name, v.name AS variety_name
            FROM market_order o
            JOIN trader t ON t.trader_id = o.trader_id
            JOIN potato_variety v ON v.variety_id = o.variety_id
            WHERE {' AND '.join(clauses)}
            ORDER BY o.placed_at DESC, o.order_id DESC
            LIMIT %s OFFSET %s
        """
        with self.db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(sql, params)
                return [_serialize_order(r) for r in cur.fetchall()]

    def get_order_detail(self, order_id: int) -> dict[str, Any]:
        with self.db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    SELECT o.*, t.name AS trader_name, v.name AS variety_name
                    FROM market_order o
                    JOIN trader t ON t.trader_id = o.trader_id
                    JOIN potato_variety v ON v.variety_id = o.variety_id
                    WHERE o.order_id = %s
                    """,
                    (order_id,),
                )
                row = cur.fetchone()
                if not row:
                    raise NotFoundError(f"Order {order_id} not found")

                cur.execute(
                    """
                    SELECT x.trade_id, x.buy_order_id, x.sell_order_id,
                           b.variety_id, x.quantity_kg, x.execution_price, x.executed_at
                    FROM trade x
                    JOIN market_order b ON b.order_id = x.buy_order_id
                    WHERE x.buy_order_id = %s OR x.sell_order_id = %s
                    ORDER BY x.executed_at ASC, x.trade_id ASC
                    """,
                    (order_id, order_id),
                )
                fills = [_serialize_trade_detail(t) for t in cur.fetchall()]

        data = _serialize_order(row)
        data["filled_kg"] = sum(f["quantity_kg"] for f in fills)
        data["fills"] = fills
        return data

    def place_order(self, payload: dict[str, Any]) -> dict[str, Any]:
        """Validate, place order + reservation atomically, then optionally match."""
        trader_id = parse_positive_int(payload.get("trader_id"), "trader_id")
        variety_id = parse_positive_int(payload.get("variety_id"), "variety_id")
        side = parse_side(payload.get("side"))
        quantity_kg = parse_positive_int(payload.get("quantity_kg"), "quantity_kg")
        limit_price = parse_price(payload.get("limit_price"), "limit_price")
        raw_lot = payload.get("lot_id")
        auto_match = payload.get("auto_match", self.db.settings.auto_match_on_place)
        if not isinstance(auto_match, bool):
            raise ValidationError("auto_match must be a boolean")

        if side == "BUY":
            if raw_lot is not None:
                raise ValidationError("BUY orders must leave lot_id null")
            validate_notional(quantity_kg, limit_price)
            lot_id = None
        else:
            if raw_lot is None:
                raise ValidationError("SELL orders must specify lot_id")
            lot_id = parse_positive_int(raw_lot, "lot_id")

        # Transaction 1: reserve stock/funds and insert order, then COMMIT BEFORE matching.
        try:
            with self.db.transaction() as conn:
                with conn.cursor() as cur:
                    cur.execute("SET @new_order_id = NULL")
                    if side == "BUY":
                        cur.execute(
                            "CALL place_buy_order(%s, %s, %s, %s, @new_order_id)",
                            (trader_id, variety_id, quantity_kg, limit_price),
                        )
                    else:
                        cur.execute(
                            "CALL place_sell_order(%s, %s, %s, %s, %s, @new_order_id)",
                            (trader_id, variety_id, lot_id, quantity_kg, limit_price),
                        )
                    cur.execute("SELECT @new_order_id AS order_id")
                    created = cur.fetchone()
                    order_id = int(created["order_id"])
        except pymysql.MySQLError as exc:
            raise map_mysql_error(exc) from exc

        # Transaction 2..N: each matched fill commits or rolls back inside settle_trade().
        trades: list[dict[str, Any]] = []
        if auto_match:
            match_result = self.match_order(order_id)
            trades = match_result["trades"]

        return {
            "order": self.get_order_detail(order_id),
            "trades": trades,
            "matched_kg": sum(t["quantity_kg"] for t in trades),
        }

    def cancel_order(self, order_id: int, trader_id: Optional[int] = None) -> dict[str, Any]:
        """Cancel an OPEN/PARTIALLY_FILLED order and release only unfilled reservation."""
        if trader_id is not None:
            trader_id = parse_positive_int(trader_id, "trader_id")
        try:
            with self.db.transaction() as conn:
                with conn.cursor() as cur:
                    cur.execute(
                        "SELECT side, remaining_kg, limit_price, status "
                        "FROM market_order WHERE order_id = %s",
                        (order_id,),
                    )
                    before = cur.fetchone()
                    cur.execute("CALL cancel_order(%s, %s)", (order_id, trader_id))
        except pymysql.MySQLError as exc:
            raise map_mysql_error(exc) from exc

        released_funds = Decimal("0.00")
        released_stock = 0
        if before:
            rem = int(before["remaining_kg"])
            if before["side"] == "BUY":
                released_funds = (Decimal(rem) * Decimal(str(before["limit_price"]))).quantize(
                    Decimal("0.01")
                )
            else:
                released_stock = rem

        return {
            "order": self.get_order_detail(order_id),
            "released_funds": decimal_str(released_funds),
            "released_stock_kg": released_stock,
        }

    def _fetch_order_and_candidates(self, order_id: int) -> tuple[OrderSnapshot, list[OrderSnapshot]]:
        with self.db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    SELECT order_id, trader_id, variety_id, lot_id, side, status,
                           limit_price, original_kg, remaining_kg, placed_at
                    FROM market_order
                    WHERE order_id = %s
                    """,
                    (order_id,),
                )
                target_row = cur.fetchone()
                if not target_row:
                    raise NotFoundError(f"Order {order_id} not found")
                target = _row_to_snapshot(target_row)
                if not target.is_matchable:
                    return target, []

                if target.side == "BUY":
                    cur.execute(
                        """
                        SELECT order_id, trader_id, variety_id, lot_id, side, status,
                               limit_price, original_kg, remaining_kg, placed_at
                        FROM market_order
                        WHERE variety_id = %s
                          AND side = 'SELL'
                          AND status IN ('OPEN', 'PARTIALLY_FILLED')
                          AND remaining_kg > 0
                          AND trader_id <> %s
                          AND limit_price <= %s
                        ORDER BY limit_price ASC, placed_at ASC, order_id ASC
                        """,
                        (target.variety_id, target.trader_id, target.limit_price),
                    )
                else:
                    cur.execute(
                        """
                        SELECT order_id, trader_id, variety_id, lot_id, side, status,
                               limit_price, original_kg, remaining_kg, placed_at
                        FROM market_order
                        WHERE variety_id = %s
                          AND side = 'BUY'
                          AND status IN ('OPEN', 'PARTIALLY_FILLED')
                          AND remaining_kg > 0
                          AND trader_id <> %s
                          AND limit_price >= %s
                        ORDER BY limit_price DESC, placed_at ASC, order_id ASC
                        """,
                        (target.variety_id, target.trader_id, target.limit_price),
                    )
                candidates = [_row_to_snapshot(r) for r in cur.fetchall()]
                return target, candidates

    def preview_matches(self, order_id: int) -> dict[str, Any]:
        """Return deterministic planned fills without modifying database state."""
        target, candidates = self._fetch_order_and_candidates(order_id)
        planned = plan_matches(target, candidates)
        return {
            "order_id": order_id,
            "remaining_kg": target.remaining_kg,
            "planned_matched_kg": sum(p.quantity_kg for p in planned),
            "matches": [
                {
                    "buy_order_id": p.buy_order_id,
                    "sell_order_id": p.sell_order_id,
                    "variety_id": p.variety_id,
                    "quantity_kg": p.quantity_kg,
                    "execution_price": decimal_str(p.execution_price),
                    "price_minor": price_to_minor_units(p.execution_price),
                    "maker_side": p.maker_side,
                }
                for p in planned
            ],
        }

    def _execute_settle_trade(self, planned: PlannedMatch) -> dict[str, Any]:
        """Call Kareem's settle_trade on a dedicated idle connection."""
        with self.db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("SET @settled_trade_id = NULL")
                cur.execute(
                    "CALL settle_trade(%s, %s, %s, %s, @settled_trade_id)",
                    (
                        planned.buy_order_id,
                        planned.sell_order_id,
                        planned.quantity_kg,
                        planned.execution_price,
                    ),
                )
                cur.execute("SELECT @settled_trade_id AS trade_id")
                trade_row = cur.fetchone()
                trade_id = int(trade_row["trade_id"])

                cur.execute(
                    """
                    SELECT x.trade_id, x.buy_order_id, x.sell_order_id,
                           b.variety_id, x.quantity_kg, x.execution_price, x.executed_at
                    FROM trade x
                    JOIN market_order b ON b.order_id = x.buy_order_id
                    WHERE x.trade_id = %s
                    """,
                    (trade_id,),
                )
                return _serialize_trade_detail(cur.fetchone())

    def match_order(self, order_id: int) -> dict[str, Any]:
        """Match an order against compatible resting orders and settle each fill atomically.

        Deadlock handling (CONTRACT.md): on MySQL 1213/1205, re-read order & book
        eligibility before retrying up to settings.settlement_max_retries times.
        """
        executed_trades: list[dict[str, Any]] = []
        skipped_conflicts = 0
        retries = 0
        max_retries = self.db.settings.settlement_max_retries

        while True:
            target, candidates = self._fetch_order_and_candidates(order_id)
            planned = plan_matches(target, candidates)
            if not planned:
                break

            candidate_match = planned[0]
            try:
                trade = self._execute_settle_trade(candidate_match)
                executed_trades.append(trade)
                retries = 0  # Reset after progress
            except pymysql.MySQLError as exc:
                code = exc.args[0] if exc.args else None
                if code in TRANSIENT_DB_ERRORS:
                    retries += 1
                    if retries >= max_retries:
                        raise ConflictError(
                            "Settlement could not complete due to repeated lock contention"
                        ) from exc
                    # Loop re-reads fresh eligibility before retrying.
                    continue
                if code == 1644:
                    # Competing buyer/seller likely filled or cancelled the candidate concurrently.
                    skipped_conflicts += 1
                    if skipped_conflicts > len(candidates) + max_retries:
                        break
                    continue
                raise map_mysql_error(exc) from exc

        return {
            "order": self.get_order_detail(order_id),
            "trades": executed_trades,
            "matched_kg": sum(t["quantity_kg"] for t in executed_trades),
            "skipped_conflicts": skipped_conflicts,
        }

    def match_pair(
        self,
        buy_order_id: int,
        sell_order_id: int,
        quantity_kg: Optional[int] = None,
    ) -> dict[str, Any]:
        """Explicitly settle a chosen compatible (BUY, SELL) pair via settle_trade."""
        if buy_order_id == sell_order_id:
            raise ValidationError("buy_order_id and sell_order_id must be distinct")

        max_retries = self.db.settings.settlement_max_retries
        for attempt in range(1, max_retries + 1):
            with self.db.connection() as conn:
                with conn.cursor() as cur:
                    cur.execute(
                        """
                        SELECT order_id, trader_id, variety_id, lot_id, side, status,
                               limit_price, original_kg, remaining_kg, placed_at
                        FROM market_order
                        WHERE order_id IN (%s, %s)
                        """,
                        (buy_order_id, sell_order_id),
                    )
                    rows = {int(r["order_id"]): _row_to_snapshot(r) for r in cur.fetchall()}

            buy = rows.get(buy_order_id)
            sell = rows.get(sell_order_id)
            if not buy or not sell:
                raise NotFoundError("Both buy_order_id and sell_order_id must exist")
            if buy.side != "BUY" or sell.side != "SELL":
                raise ValidationError("buy_order_id must be BUY and sell_order_id must be SELL")
            if buy.variety_id != sell.variety_id:
                raise ConflictError("Orders must be for the same potato variety")
            if buy.trader_id == sell.trader_id:
                raise ConflictError("Self-trades are not permitted")
            if not buy.is_matchable or not sell.is_matchable:
                raise ConflictError("Both orders must be OPEN or PARTIALLY_FILLED")
            if sell.limit_price > buy.limit_price:
                raise ConflictError("Order prices do not cross (sell limit > buy limit)")

            max_kg = min(buy.remaining_kg, sell.remaining_kg)
            fill_kg = max_kg if quantity_kg is None else parse_positive_int(quantity_kg, "quantity_kg")
            if fill_kg > max_kg:
                raise ConflictError(f"Requested quantity {fill_kg} kg exceeds matchable {max_kg} kg")

            exec_price, maker_side = execution_price_for_pair(buy, sell)
            planned = PlannedMatch(
                buy_order_id=buy.order_id,
                sell_order_id=sell.order_id,
                variety_id=buy.variety_id,
                quantity_kg=fill_kg,
                execution_price=exec_price,
                maker_side=maker_side,
            )

            try:
                trade = self._execute_settle_trade(planned)
                return {
                    "trade": trade,
                    "maker_side": maker_side,
                    "buy_order": self.get_order_detail(buy_order_id),
                    "sell_order": self.get_order_detail(sell_order_id),
                }
            except pymysql.MySQLError as exc:
                code = exc.args[0] if exc.args else None
                if code in TRANSIENT_DB_ERRORS and attempt < max_retries:
                    continue
                raise map_mysql_error(exc) from exc

        raise ConflictError("Settlement failed after repeated lock contention")

    def get_order_book(self, variety_id: int) -> dict[str, Any]:
        with self.db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT variety_id, name, quality_specification "
                    "FROM potato_variety WHERE variety_id = %s",
                    (variety_id,),
                )
                variety = cur.fetchone()
                if not variety:
                    raise NotFoundError(f"Variety {variety_id} not found")

                cur.execute(
                    """
                    SELECT o.*, t.name AS trader_name, v.name AS variety_name
                    FROM market_order o
                    JOIN trader t ON t.trader_id = o.trader_id
                    JOIN potato_variety v ON v.variety_id = o.variety_id
                    WHERE o.variety_id = %s
                      AND o.status IN ('OPEN', 'PARTIALLY_FILLED')
                      AND o.remaining_kg > 0
                    ORDER BY
                        o.side ASC,
                        CASE WHEN o.side = 'BUY' THEN -o.limit_price ELSE o.limit_price END ASC,
                        o.placed_at ASC,
                        o.order_id ASC
                    """,
                    (variety_id,),
                )
                orders = [_serialize_order(r) for r in cur.fetchall()]

                cur.execute(
                    """
                    SELECT side, limit_price, COUNT(*) AS order_count,
                           SUM(remaining_kg) AS total_remaining_kg
                    FROM market_order
                    WHERE variety_id = %s
                      AND status IN ('OPEN', 'PARTIALLY_FILLED')
                      AND remaining_kg > 0
                    GROUP BY side, limit_price
                    ORDER BY
                        side ASC,
                        CASE WHEN side = 'BUY' THEN -limit_price ELSE limit_price END ASC
                    """,
                    (variety_id,),
                )
                depth_rows = cur.fetchall()

        bids = [o for o in orders if o["side"] == "BUY"]
        asks = [o for o in orders if o["side"] == "SELL"]
        best_bid = Decimal(bids[0]["limit_price"]) if bids else None
        best_ask = Decimal(asks[0]["limit_price"]) if asks else None
        spread = (best_ask - best_bid).quantize(Decimal("0.01")) if best_bid and best_ask else None

        bid_depth = []
        ask_depth = []
        for row in depth_rows:
            price = Decimal(str(row["limit_price"]))
            entry = {
                "limit_price": decimal_str(price),
                "price_minor": price_to_minor_units(price),
                "order_count": int(row["order_count"]),
                "total_remaining_kg": int(row["total_remaining_kg"]),
            }
            if row["side"] == "BUY":
                bid_depth.append(entry)
            else:
                ask_depth.append(entry)

        return {
            "variety_id": int(variety["variety_id"]),
            "variety_name": variety["name"],
            "best_bid": decimal_str(best_bid),
            "best_ask": decimal_str(best_ask),
            "spread": decimal_str(spread),
            "bids": bids,
            "asks": asks,
            "depth": {"bids": bid_depth, "asks": ask_depth},
        }

    def get_market_trades(
        self,
        variety_id: int,
        dt_from: Optional[datetime] = None,
        dt_to: Optional[datetime] = None,
    ) -> list[dict[str, Any]]:
        """Return committed trades in half-open UTC interval [from, to).

        Matches sql/settlement/CONTRACT.md and frontend/js/session-report.mjs.
        """
        clauses = ["b.variety_id = %s"]
        params: list[Any] = [variety_id]
        if dt_from is not None:
            clauses.append("x.executed_at >= %s")
            params.append(dt_from)
        if dt_to is not None:
            clauses.append("x.executed_at < %s")
            params.append(dt_to)

        sql = f"""
            SELECT x.trade_id, b.variety_id, x.executed_at, x.execution_price, x.quantity_kg
            FROM trade x
            JOIN market_order b ON b.order_id = x.buy_order_id
            WHERE {' AND '.join(clauses)}
            ORDER BY x.executed_at ASC, x.trade_id ASC
        """
        with self.db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(sql, params)
                return [_serialize_trade_contract(r) for r in cur.fetchall()]

    def get_market_summary(self, variety_id: int) -> dict[str, Any]:
        """Return last traded price, VWAP, high/low, volume, and resting best bid/ask."""
        with self.db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT variety_id, name, quality_specification "
                    "FROM potato_variety WHERE variety_id = %s",
                    (variety_id,),
                )
                variety = cur.fetchone()
                if not variety:
                    raise NotFoundError(f"Variety {variety_id} not found")

                cur.execute(
                    """
                    SELECT
                        COUNT(x.trade_id) AS trade_count,
                        COALESCE(SUM(x.quantity_kg), 0) AS volume_kg,
                        MIN(x.execution_price) AS low_price,
                        MAX(x.execution_price) AS high_price,
                        CASE
                            WHEN SUM(x.quantity_kg) > 0
                            THEN ROUND(SUM(x.quantity_kg * x.execution_price) / SUM(x.quantity_kg), 2)
                            ELSE NULL
                        END AS vwap
                    FROM trade x
                    JOIN market_order b ON b.order_id = x.buy_order_id
                    WHERE b.variety_id = %s
                    """,
                    (variety_id,),
                )
                stats = cur.fetchone()

                cur.execute(
                    """
                    SELECT x.trade_id, x.execution_price, x.quantity_kg, x.executed_at
                    FROM trade x
                    JOIN market_order b ON b.order_id = x.buy_order_id
                    WHERE b.variety_id = %s
                    ORDER BY x.executed_at DESC, x.trade_id DESC
                    LIMIT 2
                    """,
                    (variety_id,),
                )
                recent = cur.fetchall()

                cur.execute(
                    """
                    SELECT
                        MAX(CASE WHEN side = 'BUY' THEN limit_price END) AS best_bid,
                        MIN(CASE WHEN side = 'SELL' THEN limit_price END) AS best_ask
                    FROM market_order
                    WHERE variety_id = %s
                      AND status IN ('OPEN', 'PARTIALLY_FILLED')
                      AND remaining_kg > 0
                    """,
                    (variety_id,),
                )
                top = cur.fetchone()

        last_price = Decimal(str(recent[0]["execution_price"])) if recent else None
        prev_price = Decimal(str(recent[1]["execution_price"])) if len(recent) > 1 else None
        change_pct = None
        if last_price is not None and prev_price is not None and prev_price > 0:
            change_pct = decimal_str(
                ((last_price - prev_price) * Decimal(100) / prev_price).quantize(Decimal("0.01"))
            )

        return {
            "variety_id": int(variety["variety_id"]),
            "variety_name": variety["name"],
            "quality_specification": variety["quality_specification"],
            "trade_count": int(stats["trade_count"]),
            "volume_kg": int(stats["volume_kg"]),
            "last_price": decimal_str(last_price),
            "last_price_minor": price_to_minor_units(last_price) if last_price is not None else None,
            "previous_price": decimal_str(prev_price),
            "price_change_pct": change_pct,
            "low_price": decimal_str(stats["low_price"]),
            "high_price": decimal_str(stats["high_price"]),
            "vwap": decimal_str(stats["vwap"]),
            "last_traded_at": format_utc_iso(recent[0]["executed_at"]) if recent else None,
            "best_bid": decimal_str(top["best_bid"]),
            "best_ask": decimal_str(top["best_ask"]),
        }
