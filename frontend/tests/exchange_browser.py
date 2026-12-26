"""Exercise real writes only against a fresh, expendable copy of Bilal's seed."""
import os
import sys
from pathlib import Path
from threading import Thread

from playwright.sync_api import sync_playwright, expect
from werkzeug.serving import make_server

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from serve import app

db = app.extensions["order_service"].db
if not db.settings.db_name.startswith("ipe_test_") or db.settings.db_host != "127.0.0.1":
    raise RuntimeError("Use a disposable local ipe_test_ database only")


def scalar(query):
    with db.connection() as conn, conn.cursor() as cur:
        cur.execute(query)
        return next(iter(cur.fetchone().values()))


def balance():
    return scalar("SELECT available_balance FROM wallet WHERE trader_id=1")


def stock():
    return scalar("SELECT SUM(available_kg) FROM inventory_lot WHERE owner_id=1 AND variety_id=1")


def exercise(page):
    el = page.locator
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.goto(f"http://127.0.0.1:{server.server_port}/")
    expect(el("#desk")).to_be_visible(timeout=20000)
    expect(el("#trace")).to_contain_text("$80.00")
    expect(el("#trace")).to_contain_text("$30.00")
    for width in (1440, 320, 390, 768, 1024):
        page.set_viewport_size({"width": width, "height": 850})
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), width
        if os.getenv("IPE_SCREENSHOTS") and width in (1440, 390):
            folder = Path(os.environ["IPE_SCREENSHOTS"])
            folder.mkdir(parents=True, exist_ok=True)
            page.screenshot(path=folder / f"exchange-{width}.png", full_page=True)

    cash, initial = balance(), stock()
    el("#asks button").first.click()
    el("#review").click()
    page.keyboard.press("Escape")
    assert scalar("SELECT COUNT(*) FROM market_order") == 26
    el("#review").click()
    el("#confirm").click()
    expect(el("#notice")).to_contain_text("FILLED", timeout=20000)
    assert balance() == cash - 300 and stock() == initial + 10
    assert scalar("SELECT COUNT(*) FROM ledger_entry") == 24
    assert scalar("SELECT COUNT(*) FROM settlement_exceptions") == 0

    el("#side").select_option("SELL")
    el("#price").fill("55.00")
    el("#review").click()
    el("#confirm").click()
    expect(el("#notice")).to_contain_text("OPEN", timeout=20000)
    assert stock() == initial
    el("#orders button").first.click()
    el("#confirm").click()
    expect(el("#notice")).to_contain_text("CANCELLED", timeout=20000)
    assert stock() == initial + 10
    assert scalar("SELECT COUNT(*) FROM settlement_exceptions") == 0
    # The seeded best bid is 300 kg at $29. A larger sell leaves 10 kg reserved.
    el("#bids button").first.click()
    el("#qty").fill("310")
    el("#review").click()
    el("#confirm").click()
    expect(el("#notice")).to_contain_text("PARTIALLY_FILLED", timeout=20000)
    expect(el("#orders .order").first).to_contain_text("10 kg left")
    assert balance() == cash - 300 + 8700
    assert stock() == initial + 10 - 310
    assert scalar("SELECT COUNT(*) FROM settlement_exceptions") == 0
    el("#orders button").first.click()
    el("#confirm").click()
    expect(el("#notice")).to_contain_text("CANCELLED", timeout=20000)
    expect(el("#orders .order").first).to_contain_text("10 kg cancelled")
    assert stock() == initial + 10 - 300
    assert balance() == cash - 300 + 8700

    # Reject a buy larger than the wallet, without duplicating or losing orders.
    before = scalar("SELECT COUNT(*) FROM market_order")
    el("#side").select_option("BUY")
    el("#price").fill("10000")
    el("#review").click()
    el("#confirm").click()
    expect(el("#notice")).to_contain_text("Not enough money", timeout=20000)
    expect(el("#refresh")).to_be_enabled(timeout=20000)
    assert scalar("SELECT COUNT(*) FROM market_order") == before
    assert scalar("SELECT COUNT(*) FROM ledger_entry") == 26
    assert scalar("SELECT COUNT(*) FROM settlement_exceptions") == 0
    el("header a").last.click()
    el("#reportOpen").click()
    el("#apiSource").click()
    el("input[name=day]").fill("2026-12-18")
    el("#reportQuery button").click()
    expect(el("#reportTotals")).to_contain_text("$31,000.00", timeout=15000)
    assert not errors, errors


if scalar("SELECT COUNT(*) FROM market_order") != 26 or scalar("SELECT COUNT(*) FROM trade") != 11:
    raise RuntimeError("Expected a fresh seed with 26 orders and 11 trades")
server = make_server("127.0.0.1", 0, app, threaded=True)
Thread(target=server.serve_forever, daemon=True).start()
try:
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=os.getenv("CHROMIUM_PATH"))
        exercise(browser.new_page(reduced_motion="reduce"))
        browser.close()
finally:
    server.shutdown()
    server.server_close()
print("PASS: real order, ledger, balances, inventory, cancellation, session report and layout")
