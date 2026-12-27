"""Configuration for the International Potato Exchange (IPE) Flask backend."""

from __future__ import annotations

import os
from dataclasses import dataclass

try:
    from dotenv import load_dotenv

    load_dotenv()
except ImportError:
    # python-dotenv is optional when environment variables are supplied directly.
    pass


def _env_bool(name: str, default: bool) -> bool:
    raw = os.getenv(name)
    if raw is None:
        return default
    return raw.strip().lower() in {"1", "true", "yes", "on"}


@dataclass(frozen=True)
class Settings:
    db_host: str = "127.0.0.1"
    db_port: int = 3306
    db_user: str = "root"
    db_password: str = ""
    db_name: str = "ipe"
    db_connect_timeout: int = 5
    auto_match_on_place: bool = True
    settlement_max_retries: int = 3
    cors_origins: str = "*"

    @classmethod
    def from_env(cls) -> "Settings":
        return cls(
            db_host=os.getenv("DB_HOST", cls.db_host),
            db_port=int(os.getenv("DB_PORT", str(cls.db_port))),
            db_user=os.getenv("DB_USER", cls.db_user),
            db_password=os.getenv("DB_PASSWORD", cls.db_password),
            db_name=os.getenv("DB_NAME", cls.db_name),
            db_connect_timeout=int(os.getenv("DB_CONNECT_TIMEOUT", str(cls.db_connect_timeout))),
            auto_match_on_place=_env_bool("AUTO_MATCH_ON_PLACE", cls.auto_match_on_place),
            settlement_max_retries=max(1, int(os.getenv("SETTLEMENT_MAX_RETRIES", str(cls.settlement_max_retries)))),
            cors_origins=os.getenv("CORS_ORIGINS", cls.cors_origins),
        )
