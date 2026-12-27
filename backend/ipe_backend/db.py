"""MySQL 8 InnoDB connection helpers and error classification."""

from __future__ import annotations

from contextlib import contextmanager
from typing import Iterator

import pymysql
from pymysql.cursors import DictCursor

from .config import Settings
from .validation import ConflictError, NotFoundError, ValidationError

# Transient MySQL concurrency errors eligible for bounded retry AFTER re-reading state.
TRANSIENT_DB_ERRORS = frozenset({1205, 1213})  # lock wait timeout, deadlock


def map_mysql_error(exc: pymysql.MySQLError) -> Exception:
    """Translate MySQL stored procedure SIGNAL errors into HTTP-friendly domain errors."""
    code = exc.args[0] if exc.args else None
    message = str(exc.args[1]) if len(exc.args) > 1 else str(exc)

    if code == 1644:  # SIGNAL SQLSTATE '45000'
        lower = message.lower()
        if "not found" in lower:
            return NotFoundError(message)
        if any(
            token in lower
            for token in (
                "not enough",
                "insufficient",
                "cannot release",
                "exceeds",
                "not open",
                "already",
                "self-trade",
                "overfill",
                "does not own",
                "only open or partially_filled",
                "no remaining quantity",
                "missing or ineligible",
            )
        ):
            return ConflictError(message)
        return ValidationError(message)
    if code in (1062, 1451, 1452, 3819):  # unique, fk, check constraint violation
        return ConflictError(message)
    return exc


class Database:
    """Creates dedicated MySQL 8 InnoDB connections with UTC and strict SQL mode."""

    def __init__(self, settings: Settings) -> None:
        self.settings = settings

    def connect(self) -> pymysql.Connection:
        conn = pymysql.connect(
            host=self.settings.db_host,
            port=self.settings.db_port,
            user=self.settings.db_user,
            password=self.settings.db_password,
            database=self.settings.db_name,
            charset="utf8mb4",
            cursorclass=DictCursor,
            autocommit=False,
            connect_timeout=self.settings.db_connect_timeout,
            init_command=(
                "SET time_zone = '+00:00', "
                "SESSION sql_mode = CONCAT_WS(',', @@SESSION.sql_mode, "
                "'STRICT_TRANS_TABLES', 'NO_ENGINE_SUBSTITUTION')"
            ),
        )
        return conn

    @contextmanager
    def connection(self) -> Iterator[pymysql.Connection]:
        """Yield a dedicated idle connection and always close it on exit."""
        conn = self.connect()
        try:
            yield conn
        finally:
            conn.close()

    @contextmanager
    def transaction(self) -> Iterator[pymysql.Connection]:
        """Yield a connection inside an explicit transaction (COMMIT/ROLLBACK owned here)."""
        conn = self.connect()
        try:
            conn.begin()
            yield conn
            conn.commit()
        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()
