"""Deterministic price-time priority matching engine for IPE.

Execution rule:
    - Price-Time Priority (FIFO) on compatible opposite-side OPEN/PARTIALLY_FILLED
      orders of the same variety_id, excluding self-trades (buyer_id != seller_id).
    - Execution price = resting (maker) order's limit_price, where the resting
      order is the one with the earlier (placed_at, order_id) tuple.
    - Guarantees sell.limit_price <= execution_price <= buy.limit_price.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime
from decimal import Decimal
from typing import Iterable, List, Optional

OPEN_STATUSES = frozenset({"OPEN", "PARTIALLY_FILLED"})


@dataclass(frozen=True)
class OrderSnapshot:
    order_id: int
    trader_id: int
    variety_id: int
    side: str
    status: str
    limit_price: Decimal
    original_kg: int
    remaining_kg: int
    placed_at: datetime
    lot_id: Optional[int] = None

    @property
    def is_matchable(self) -> bool:
        return self.status in OPEN_STATUSES and self.remaining_kg > 0

    @property
    def time_key(self) -> tuple[datetime, int]:
        return (self.placed_at, self.order_id)


@dataclass(frozen=True)
class PlannedMatch:
    buy_order_id: int
    sell_order_id: int
    variety_id: int
    quantity_kg: int
    execution_price: Decimal
    maker_side: str


def is_compatible_pair(buy: OrderSnapshot, sell: OrderSnapshot) -> bool:
    """Return True iff buy and sell orders can legally match."""
    return (
        buy.side == "BUY"
        and sell.side == "SELL"
        and buy.order_id != sell.order_id
        and buy.variety_id == sell.variety_id
        and buy.trader_id != sell.trader_id
        and buy.is_matchable
        and sell.is_matchable
        and sell.limit_price <= buy.limit_price
    )


def execution_price_for_pair(buy: OrderSnapshot, sell: OrderSnapshot) -> tuple[Decimal, str]:
    """Return (execution_price, maker_side) using the resting (maker) order price."""
    if not is_compatible_pair(buy, sell):
        raise ValueError("Orders are not compatible for matching")
    if sell.time_key < buy.time_key:
        price, maker = sell.limit_price, "SELL"
    else:
        price, maker = buy.limit_price, "BUY"
    if not (sell.limit_price <= price <= buy.limit_price):
        raise ValueError(f"Execution price {price} outside [{sell.limit_price}, {buy.limit_price}]")
    return price, maker


def sort_candidates(incoming_side: str, candidates: Iterable[OrderSnapshot]) -> List[OrderSnapshot]:
    """Sort opposite-side candidates by deterministic price-time priority."""
    if incoming_side == "BUY":
        # Lowest ask price first, then earliest placed_at, then lowest order_id.
        return sorted(candidates, key=lambda o: (o.limit_price, o.placed_at, o.order_id))
    if incoming_side == "SELL":
        # Highest bid price first, then earliest placed_at, then lowest order_id.
        return sorted(candidates, key=lambda o: (-o.limit_price, o.placed_at, o.order_id))
    raise ValueError(f"Invalid side: {incoming_side}")


def plan_matches(target: OrderSnapshot, candidates: Iterable[OrderSnapshot]) -> List[PlannedMatch]:
    """Build an ordered list of PlannedMatch fills for target against candidates.

    Does not mutate snapshots. Stops once target.remaining_kg is exhausted.
    """
    if not target.is_matchable:
        return []

    left = target.remaining_kg
    planned: List[PlannedMatch] = []

    for opp in sort_candidates(target.side, candidates):
        if left <= 0:
            break
        if target.side == "BUY":
            buy, sell = target, opp
        else:
            buy, sell = opp, target

        if not is_compatible_pair(buy, sell):
            continue

        fill_kg = min(left, opp.remaining_kg)
        exec_price, maker_side = execution_price_for_pair(buy, sell)
        planned.append(
            PlannedMatch(
                buy_order_id=buy.order_id,
                sell_order_id=sell.order_id,
                variety_id=target.variety_id,
                quantity_kg=fill_kg,
                execution_price=exec_price,
                maker_side=maker_side,
            )
        )
        left -= fill_kg

    return planned
