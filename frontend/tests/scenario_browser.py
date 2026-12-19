"""Day 4 checks for the simulated offer, execution, and replay."""
import os
from pathlib import Path

from playwright.sync_api import sync_playwright
from browser_fixture import load

out = os.environ.get("IPE_SCREENSHOTS")


def capture(page, name):
    if out:
        Path(out).mkdir(parents=True, exist_ok=True)
        page.screenshot(path=str(Path(out) / f"{name}.png"), full_page=True,
                        animations="disabled")


with sync_playwright() as playwright:
    browser = playwright.chromium.launch(
        executable_path=os.environ.get("CHROMIUM_PATH", "/usr/bin/chromium"),
        args=["--no-sandbox"],
    )
    page = browser.new_page(viewport={"width": 1440, "height": 1000})
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    load(page)
    el = page.locator
    page.set_default_timeout(4000)
    el("#release").focus()
    page.keyboard.press("Enter")
    assert el("#lastPrice").inner_text() == "80.00"
    assert "flash" not in el("#lastPrice").evaluate("e => e.className")
    assert el("#stage1").get_attribute("aria-current") == "step"
    assert el("#asks .incoming").count() == 1
    assert el("#tradeCount").inner_text() == "1 EXECUTION"
    assert el("#volume").inner_text() == "200 kg"
    el("#recent").click()
    assert "No trades" in el("#trades").inner_text()
    assert el("#tradeCount").inner_text() == "0 EXECUTIONS"
    assert el("#certificateOpen").is_hidden()
    assert el("#volume").inner_text() == "200 kg"
    capture(page, "ipe-offer")
    el("#release").focus()
    page.keyboard.press("Enter")
    assert el("#reset").evaluate("e => e === document.activeElement")
    assert el("#stage2").get_attribute("aria-current") == "step"
    assert "flash" in el("#lastPrice").evaluate("e => e.className")
    assert "62.5%" in el("#chart .price-gap").text_content()
    assert el("#trades tr").count() == 1
    assert "demo-002" in el("#trades").inner_text()
    assert el("#certificateOpen").is_visible()
    el("#recent").click()
    assert el("#trades tr").count() == 2
    assert el("[data-candle][tabindex='0']").count() == 1
    el("[data-candle][tabindex='0']").focus()
    for key, time in [("ArrowLeft", "09:00"), ("Home", "08:00"),
                      ("ArrowRight", "08:05"), ("End", "09:15")]:
        page.keyboard.press(key)
        assert time in el("#candleInfo").inner_text()
        assert el("[data-candle][tabindex='0']").evaluate(
            "e => e === document.activeElement && e.getAttribute('aria-pressed') === 'true'"
        )
    page.keyboard.press("Tab")
    assert el("#recent").evaluate("e => e === document.activeElement")
    el("#certificateOpen").click()
    page.keyboard.press("Escape")
    page.wait_for_function("document.activeElement.id === 'certificateOpen'")
    for field, value, message in [
        ("qty", "", "quantity"), ("qty", "1.5", "whole"), ("qty", "0", "1,000,000"),
        ("qty", "1000001", "1,000,000"), ("limit", "", "price"),
        ("limit", "0", "0.01"), ("limit", "0.001", "0.01"),
        ("limit", "1.123", "decimal"), ("limit", "1000001", "1,000,000"),
    ]:
        el("#" + field).fill(value)
        assert message in el("#" + field + "Error").inner_text().lower()
        assert el("#" + field).get_attribute("aria-invalid") == "true"
        assert el("#preview").is_disabled() and el("#estimate").inner_text() == "—"
        el("#" + field).fill("200" if field == "qty" else "80")
        assert el("#" + field + "Error").is_hidden()
        assert el("#preview").is_enabled()
    el("#limit").fill("0.01")
    assert el("#estimate").inner_text() == "Rs. 2.00"
    el("#recent").click()
    el("#reset").click()
    assert el("#release").evaluate("e => e === document.activeElement")
    assert el("#recent").get_attribute("aria-pressed") == "false"
    assert el("#chart .price-gap").count() == 0
    assert el("#limit").input_value() == "0.01"
    assert el("#lastPrice").inner_text() == "80.00"
    page.emulate_media(reduced_motion="reduce")
    for width in (320, 390, 620, 640, 768, 960, 1024, 1280, 1440):
        page.set_viewport_size({"width": width, "height": 844})
        load(page)
        el("#release").click()
        el("#release").click()
        assert el("#lastPrice").evaluate("e => getComputedStyle(e).animationName") == "none"
        for tab in ("candle", "depth", "price"):
            el("#" + tab + "Tab").click()
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), (width, tab)
            clipped = el("#chart text").evaluate_all("""nodes => nodes.filter(n => {
                const b = n.getBBox();
                return b.x < -1 || b.x + b.width > 701;
            }).map(n => n.textContent)""")
            assert not clipped, (width, tab, clipped)
        if width == 390:
            el("#candleTab").click()
            el("#qty").fill("3.5")
            capture(page, "ipe-mobile-validation")
    # Exercise an actual load failure and allow only the retry to import the module.
    page.route("**/prototype/history.mjs", lambda route: route.abort(), times=1)
    page.reload()
    el("#loadError").wait_for()
    assert el(".frame").is_hidden()
    assert el("#retry").evaluate("e => e === document.activeElement")
    el("#retry").click()
    page.wait_for_function("document.getElementById('lastPrice').textContent === '80.00'")
    assert el("#loadError").is_hidden()
    assert not el(".frame").evaluate("e => e.inert")

    mobile = browser.new_page(viewport={"width": 390, "height": 844},
                              has_touch=True, is_mobile=True)
    mobile.on("pageerror", lambda error: errors.append(str(error)))
    load(mobile)
    mobile.locator("#release").tap()
    mobile.locator("#release").tap()
    mobile.locator('[data-candle="0"]').tap()
    assert "08:00" in mobile.locator("#candleInfo").inner_text()
    mobile.locator('[data-book-side="BUY"][data-book-price="30"]').tap()
    assert mobile.locator("#limit").input_value() == "30"
    assert mobile.locator("#estimate").inner_text() == "Rs. 6,000.00"
    assert not errors, errors
    browser.close()
print("PASS: offer, sale, tape filter, keyboard, validation, reduced motion, retry, touch and 9 widths")
