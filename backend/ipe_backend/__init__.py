"""Flask application factory for the International Potato Exchange (IPE) backend."""

from __future__ import annotations

from typing import TYPE_CHECKING, Optional

from .config import Settings

if TYPE_CHECKING:
    from flask import Flask
    from .services import OrderEngineService


def create_app(
    settings: Optional[Settings] = None,
    *,
    service: Optional["OrderEngineService"] = None,
) -> "Flask":
    """Create and configure the Flask app.

    Pass a custom `service` in unit/API tests to avoid requiring a live DB.
    Imports Flask and PyMySQL lazily so pure domain modules (`matching`,
    `validation`) remain usable without web or database dependencies.
    """
    from flask import Flask
    from .routes import api

    app = Flask(__name__)
    cfg = settings or Settings.from_env()
    app.config["IPE_SETTINGS"] = cfg
    app.json.sort_keys = False

    if service is None:
        from .db import Database
        from .services import OrderEngineService

        db = Database(cfg)
        service = OrderEngineService(db)
    app.extensions["order_service"] = service

    app.register_blueprint(api)

    @app.after_request
    def _add_cors_headers(response):
        response.headers["Access-Control-Allow-Origin"] = cfg.cors_origins
        response.headers["Access-Control-Allow-Headers"] = "Content-Type"
        response.headers["Access-Control-Allow-Methods"] = "GET, POST, OPTIONS"
        return response

    return app
