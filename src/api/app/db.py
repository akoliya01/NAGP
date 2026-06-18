from typing import Any

from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

from app.config import settings


pool: ConnectionPool | None = None


def _new_pool() -> ConnectionPool:
    return ConnectionPool(
        conninfo=settings.db_conninfo,
        min_size=settings.pool_min_size,
        max_size=settings.pool_max_size,
        kwargs={"autocommit": True, "row_factory": dict_row},
        open=False,
    )


def _require_pool() -> ConnectionPool:
    if pool is None:
        open_pool()
    return pool


def open_pool() -> None:
    global pool

    if pool is None:
        pool = _new_pool()

    try:
        pool.open(wait=True, timeout=20)
    except Exception:
        pool.close()
        pool = None
        raise


def close_pool() -> None:
    global pool
    if pool is not None:
        pool.close()
        pool = None


def check_connection() -> bool:
    active_pool = _require_pool()
    with active_pool.connection() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT 1")
            return cur.fetchone() is not None


def fetch_records() -> list[dict[str, Any]]:
    active_pool = _require_pool()
    with active_pool.connection() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT id, name, category, price FROM products ORDER BY id")
            rows = cur.fetchall()
            return [dict(row) for row in rows]
