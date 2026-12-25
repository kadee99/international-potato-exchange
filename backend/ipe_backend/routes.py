"""Flask REST API routes for the IPE Order Engine."""

from __future__ import annotations

from flask import Blueprint, current_app, jsonify, request

from .services import OrderEngineService
from .validation import (
    ConflictError,
    NotFoundError,
    ValidationError,
    parse_positive_int,
    parse_utc_timestamp,
    parse_variety_id_str,
)

api = Blueprint("ipe_api", __name__, url_prefix="/api")


def _service() -> OrderEngineService:
    return current_app.extensions["order_service"]


def _json_body() -> dict:
    body = request.get_json(silent=True)
    if not isinstance(body, dict):
        raise ValidationError("Request body must be a JSON object")
    return body


@api.errorhandler(ValidationError)
def _handle_validation(exc: ValidationError):
    return jsonify({"error": "validation_error", "message": str(exc)}), 400


@api.errorhandler(NotFoundError)
def _handle_not_found(exc: NotFoundError):
    return jsonify({"error": "not_found", "message": str(exc)}), 404


@api.errorhandler(ConflictError)
def _handle_conflict(exc: ConflictError):
    return jsonify({"error": "conflict", "message": str(exc)}), 409


@api.errorhandler(Exception)
def _handle_unexpected(exc: Exception):
    current_app.logger.exception("Unhandled API error")
    return jsonify({"error": "internal_error", "message": "Database or server error"}), 500


@api.get("/health")
def health():
    return jsonify(_service().health_check())


@api.get("/varieties")
def list_varieties():
    return jsonify(_service().list_varieties())


@api.get("/traders")
def list_traders():
    return jsonify(_service().list_traders())


@api.get("/traders/<int:trader_id>/orders")
def list_trader_orders(trader_id: int):
    status = request.args.get("status")
    limit = parse_positive_int(request.args.get("limit", "100"), "limit", maximum=500)
    offset_raw = request.args.get("offset", "0")
    if not offset_raw.isdigit():
        raise ValidationError("offset must be a non-negative integer")
    return jsonify(
        _service().list_orders(
            trader_id=trader_id,
            status=status,
            limit=limit,
            offset=int(offset_raw),
        )
    )


@api.get("/orders")
def list_orders():
    variety_id = (
        parse_positive_int(request.args["variety_id"], "variety_id")
        if "variety_id" in request.args
        else None
    )
    trader_id = (
        parse_positive_int(request.args["trader_id"], "trader_id")
        if "trader_id" in request.args
        else None
    )
    side = request.args.get("side")
    status = request.args.get("status")
    limit = parse_positive_int(request.args.get("limit", "100"), "limit", maximum=500)
    offset_raw = request.args.get("offset", "0")
    if not offset_raw.isdigit():
        raise ValidationError("offset must be a non-negative integer")
    return jsonify(
        _service().list_orders(
            variety_id=variety_id,
            trader_id=trader_id,
            side=side,
            status=status,
            limit=limit,
            offset=int(offset_raw),
        )
    )


@api.get("/orders/<int:order_id>")
def get_order(order_id: int):
    return jsonify(_service().get_order_detail(order_id))


@api.post("/orders")
def place_order():
    result = _service().place_order(_json_body())
    return jsonify(result), 201


@api.get("/orders/<int:order_id>/matches")
def preview_matches(order_id: int):
    return jsonify(_service().preview_matches(order_id))


@api.post("/orders/<int:order_id>/match")
def match_order(order_id: int):
    return jsonify(_service().match_order(order_id))


@api.post("/orders/match-pair")
def match_pair():
    body = _json_body()
    buy_id = parse_positive_int(body.get("buy_order_id"), "buy_order_id")
    sell_id = parse_positive_int(body.get("sell_order_id"), "sell_order_id")
    qty = body.get("quantity_kg")
    return jsonify(_service().match_pair(buy_id, sell_id, qty))


@api.post("/orders/<int:order_id>/cancel")
def cancel_order(order_id: int):
    body = request.get_json(silent=True) or {}
    if not isinstance(body, dict):
        raise ValidationError("Request body must be a JSON object")
    trader_id = body.get("trader_id")
    return jsonify(_service().cancel_order(order_id, trader_id))


@api.get("/markets/<variety_id>/orderbook")
def get_orderbook(variety_id: str):
    vid = parse_variety_id_str(variety_id)
    return jsonify(_service().get_order_book(vid))


@api.get("/markets/<variety_id>/trades")
def get_market_trades(variety_id: str):
    """Exact read contract from sql/settlement/CONTRACT.md & session-report.mjs.

    Returns a JSON array of committed trades in half-open UTC [from, to),
    sorted by executed_at ASC, trade_id ASC.
    """
    vid = parse_variety_id_str(variety_id)
    raw_from = request.args.get("from")
    raw_to = request.args.get("to")
    dt_from = parse_utc_timestamp(raw_from, "from") if raw_from is not None else None
    dt_to = parse_utc_timestamp(raw_to, "to") if raw_to is not None else None
    if dt_from is not None and dt_to is not None and dt_from >= dt_to:
        raise ValidationError("'from' must be strictly earlier than 'to'")
    return jsonify(_service().get_market_trades(vid, dt_from, dt_to))


@api.get("/markets/<variety_id>/summary")
def get_market_summary(variety_id: str):
    vid = parse_variety_id_str(variety_id)
    return jsonify(_service().get_market_summary(vid))
