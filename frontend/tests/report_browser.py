"""Exercise the actual desk with intercepted, read-only API responses."""
import os
from pathlib import Path
from playwright.sync_api import sync_playwright, expect
from browser_fixture import load

with sync_playwright() as p:
    browser = p.chromium.launch(executable_path=os.environ.get("CHROMIUM_PATH", "/usr/bin/chromium"))
    page = browser.new_page(viewport={"width": 1440, "height": 900}, reduced_motion="reduce")
    errors = []
    page.on("pageerror", lambda exc: errors.append(str(exc)))
    load(page)
    el = page.locator
    el("#release").click()
    el("#recent").click()
    expect(el("#certificateOpen")).to_be_hidden()
    el("#reportOpen").click()
    expect(el("#reportCount")).to_have_text("1 execution · Full session")
    page.keyboard.press("Escape")
    el("#release").click()
    el("#reportOpen").click()
    expect(el("#reportTotals")).to_contain_text("$31,000.00")
    expect(el("#reportTotals")).to_contain_text("$44.29")
    expect(el("#reportMove")).to_have_text("-62.50% from open")
    expect(el("#profile")).to_contain_text("71.4%")
    with page.expect_download() as download:
        el("#exportTrades").click()
    csv = download.value
    assert csv.suggested_filename == "ipe-demo-russet-2026-12-16.csv"
    assert len(csv.path().read_text().splitlines()) == 3
    for width in (1440, 320, 390):
        page.set_viewport_size({"width": width, "height": 800})
        assert el("#report").evaluate("e=>e.scrollWidth<=e.clientWidth")
        if os.getenv("IPE_SCREENSHOTS"):
            folder = Path(os.environ["IPE_SCREENSHOTS"])
            folder.mkdir(exist_ok=True, parents=True)
            page.screenshot(path=folder / f"report-{width}.png")
    el("#apiSource").click()
    expect(el("#exportTrades")).to_be_hidden()
    assert el("#report").evaluate("e=>e.scrollWidth<=e.clientWidth")
    el("#reportQuery input[name=day]").fill("2026-12-22")
    record = dict(id="7", varietyId="1", sequence=7, priceMinor=725,
                  quantityKg=40, executedAt="2026-12-22T14:00:00Z")
    replies = [(503, []), (200, []), (200, [dict(record, varietyId="2")]), (200, [record])]
    def respond(route):
        assert route.request.method == "GET"
        assert "from=2026-12-22T" in route.request.url and "to=2026-12-23T" in route.request.url
        code, data = replies.pop(0)
        route.fulfill(status=code, json=data)
    page.route("**/api/markets/1/trades?*", respond)
    for message in ["unavailable", "No executions", "Invalid session", "API · Variety 1"]:
        el("#reportQuery button").click()
        expect(el("#reportStatus")).to_contain_text(message)
        if replies:
            expect(el("#exportTrades")).to_be_hidden()
    expect(el("#reportLast")).to_have_text("$7.25")
    expect(el("#reportTotals")).to_contain_text("$290.00")
    with page.expect_download() as download:
        el("#exportTrades").click()
    assert "api,1,7,2026-12-22T14:00:00Z,40,7.25,290.00" in download.value.path().read_text()
    el("#reportQuery input[name=variety]").fill("3")
    expect(el("#exportTrades")).to_be_hidden()
    pending = []
    page.route("**/api/markets/3/trades?*", lambda route: pending.append(route))
    with page.expect_request("**/api/markets/3/trades?*"):
        el("#reportQuery button").click()
    expect(el("#reportStatus")).to_contain_text("Loading")
    el("#demoSource").click()
    pending[0].fulfill(json=[dict(record, varietyId="3")])
    expect(el("#reportLast")).to_have_text("$30.00")
    page.keyboard.press("Escape")
    expect(el("#reportOpen")).to_be_focused()
    expect(el("#lastPrice")).to_have_text("$30.00")
    assert not errors, errors
    browser.close()
    print("PASS: report, export, source isolation, API errors, mobile and focus")
