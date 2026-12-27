"""Strict input validation and decimal formatting for IPE orders and markets."""

from __future__ import annotations

import re
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation
from typing import Any

MAX_INT32 = 2_147_483_647
MAX_PRICE = Decimal("99999999.99")
MAX_NOTIONAL = Decimal("9999999999.99")

VALID_SIDES = frozenset({"BUY", "SELL"})
VALID_STATUSES = frozenset({"OPEN", "PARTIALLY_FILLED", "FILLED", "CANCELLED"})
_ID_PATTERN = re.compile(r"^[1-9]\d{0,9}$")
_ISO_UTC_PATTERN = re.compile(
    r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|\+00:00)$"
)


class ValidationError(ValueError):
    """Raised when client input violates API or domain schema constraints."""


class NotFoundError(LookupError):
    """Raised when a requested entity does not exist."""


class ConflictError(RuntimeError):
    """Raised when an operation violates current market/wallet/inventory state."""


def parse_positive_int(value: Any, field_name: str, *, maximum: int = MAX_INT32) -> int:
    if isinstance(value, bool):
        raise ValidationError(f"{field_name} must be a positive whole integer")
    if isinstance(value, int):
        parsed = value
    elif isinstance(value, str) and value.strip().isdigit():
        parsed = int(value.strip())
    elif isinstance(value, float):
        raise ValidationError(f"{field_name} must be a whole integer, not a float")
    else:
        raise ValidationError(f"{field_name} must be a positive whole integer")
    if parsed <= 0 or parsed > maximum:
        raise ValidationError(f"{field_name} must be between 1 and {maximum}")
    return parsed


def parse_variety_id_str(raw: str) -> int:
    if not isinstance(raw, str) or not _ID_PATTERN.match(raw):
        raise ValidationError("Invalid variety ID")
    value = int(raw)
    if value > MAX_INT32:
        raise ValidationError("Invalid variety ID")
    return value


def parse_price(value: Any, field_name: str = "limit_price") -> Decimal:
    """Parse a positive price with at most 2 decimal places using exact Decimal."""
    if isinstance(value, bool):
        raise ValidationError(f"{field_name} must be a positive decimal price")
    if isinstance(value, float):
        raise ValidationError(f"{field_name} must be passed as a decimal string or integer")
    if isinstance(value, Decimal):
        dec = value
    elif isinstance(value, (int, str)):
        raw = str(value).strip()
        if not raw:
            raise ValidationError(f"{field_name} is required")
        try:
            dec = Decimal(raw)
        except InvalidOperation as exc:
            raise ValidationError(f"{field_name} must be a valid decimal number") from exc
    else:
        raise ValidationError(f"{field_name} must be a positive decimal price")

    if not dec.is_finite() or dec <= 0:
        raise ValidationError(f"{field_name} must be greater than zero")
    quantized = dec.quantize(Decimal("0.01"))
    if dec != quantized:
        raise ValidationError(f"{field_name} must have at most 2 decimal places")
    if quantized > MAX_PRICE:
        raise ValidationError(f"{field_name} exceeds maximum allowed price ({MAX_PRICE})")
    return quantized


def validate_notional(quantity_kg: int, limit_price: Decimal) -> Decimal:
    notional = (Decimal(quantity_kg) * limit_price).quantize(Decimal("0.01"))
    if notional > MAX_NOTIONAL:
        raise ValidationError(f"Order notional {notional} exceeds DECIMAL(12,2) limit")
    return notional


def parse_side(value: Any) -> str:
    if not isinstance(value, str):
        raise ValidationError("side must be 'BUY' or 'SELL'")
    side = value.strip().upper()
    if side not in VALID_SIDES:
        raise ValidationError("side must be 'BUY' or 'SELL'")
    return side


def parse_status(value: Any) -> str:
    if not isinstance(value, str):
        raise ValidationError("Invalid order status")
    status = value.strip().upper()
    if status not in VALID_STATUSES:
        raise ValidationError(f"status must be one of {sorted(VALID_STATUSES)}")
    return status


def parse_utc_timestamp(value: Any, field_name: str) -> datetime:
    """Parse an ISO-8601 UTC timestamp and return a naive UTC datetime for MySQL DATETIME."""
    if not isinstance(value, str) or not _ISO_UTC_PATTERN.match(value.strip()):
        raise ValidationError(f"{field_name} must be an ISO-8601 UTC timestamp ending in Z")
    raw = value.strip()
    if raw.endswith("Z"):
        raw = raw[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(raw)
    except ValueError as exc:
        raise ValidationError(f"{field_name} is not a valid calendar timestamp") from exc
    return dt.astimezone(timezone.utc).replace(tzinfo=None)


def format_utc_iso(value: datetime | str) -> str:
    """Format a MySQL UTC DATETIME as ISO-8601 UTC ending in 'Z'."""
    if isinstance(value, str):
        dt = datetime.fromisoformat(value.replace("Z", "+00:00"))
    else:
        dt = value
    if dt.tzinfo is not None:
        dt = dt.astimezone(timezone.utc).replace(tzinfo=None)
    if dt.microsecond:
        millis = dt.microsecond // 1000
        return f"{dt.strftime('%Y-%m-%dT%H:%M:%S')}.{millis:03d}Z"
    return f"{dt.strftime('%Y-%m-%dT%H:%M:%S')}Z"


def price_to_minor_units(price: Decimal | str | int) -> int:
    """Convert DECIMAL(10,2) USD price to integer USD cents (priceMinor) exactly."""
    dec = Decimal(str(price))
    if dec != dec.quantize(Decimal("0.01")):
        raise ValueError(f"Price {price} has sub-cent precision")
    return int(dec * 100)


def decimal_str(value: Decimal | None) -> str | None:
    if value is None:
        return None
    return f"{Decimal(str(value)):.2f}"
