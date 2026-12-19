"""Regression checks for the PotatoStreet identity and existing market behavior.
Set IPE_URL to exercise a served application; otherwise route the actual
repository files through Playwright at a private test origin.
"""
from pathlib import Path
import os
from playwright.sync_api import sync_playwright
from browser_fixture import load

out = os.environ.get('IPE_SCREENSHOTS')

def capture(page, name):
    if out:
        Path(out).mkdir(parents=True, exist_ok=True)
        page.screenshot(path=str(Path(out)/name), full_page=True, animations='disabled')

with sync_playwright() as p:
    browser = p.chromium.launch(executable_path=os.environ.get('CHROMIUM_PATH', '/usr/bin/chromium'), args=['--no-sandbox'])
    page = browser.new_page(viewport={'width':1440, 'height':1000}, reduced_motion='reduce')
    errors = []
    page.on('pageerror', lambda error: errors.append(str(error)))
    load(page)
    assert page.locator('.brand-mark').count() == 1
    assert page.locator('.edition').count() == 1
    assert page.locator('#lastPrice').inner_text() == '$80.00'
    capture(page, 'ipe-identity-opening.png')
    page.locator('#release').click()
    assert page.locator('#lastPrice').inner_text() == '$80.00'
    assert '10,000' in page.locator('#asks').inner_text()
    page.locator('#release').click()
    assert page.locator('#lastPrice').inner_text() == '$30.00'
    assert page.locator('#change').inner_text() == '−62.5%'
    assert '700' in page.locator('#volume').inner_text()
    assert '9,500' in page.locator('#asks').inner_text()
    assert '44.29' in page.locator('#vwap').inner_text()
    assert '31,000' in page.locator('#turnover').inner_text()
    page.locator('#priceTab').click()
    markers = page.locator('#chart circle').evaluate_all('(nodes)=>nodes.map(n=>Number(n.getAttribute("cy")))')
    assert len(markers) == 2 and all(35 <= y <= 235 for y in markers) and markers[0] < markers[1]
    assert page.locator('.headline').evaluate('(el)=>getComputedStyle(el).backgroundColor') == 'rgb(181, 52, 40)'
    capture(page, 'ipe-identity-crash.png')
    page.locator('#depthTab').click()
    assert page.locator('#chartTitle').inner_text() == 'Displayed market depth'
    page.locator('#priceTab').click()
    page.locator('#sell').click()
    page.locator('#qty').fill('250')
    page.locator('#limit').fill('31.25')
    assert '7,812.50' in page.locator('#estimate').inner_text()
    page.locator('#preview').click()
    assert 'SELL' in page.locator('#notice').inner_text() and 'No order submitted' in page.locator('#notice').inner_text()
    page.locator('#qty').fill('0')
    assert page.locator('#preview').is_disabled()
    page.locator('#reset').click()
    assert page.locator('#lastPrice').inner_text() == '$80.00'
    assert page.locator('.headline').evaluate('(el)=>getComputedStyle(el).backgroundColor') == 'rgb(231, 247, 104)'
    for width in (1024, 768, 390):
        page.set_viewport_size({'width':width, 'height':844})
        load(page)
        assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), f'overflow at {width}'
        if width == 390:
            capture(page, 'ipe-identity-mobile.png')
    assert not errors, errors
    browser.close()
print('PASS: identity, market scenario, price/volume/VWAP, depth, order preview, reset, 3 responsive widths, zero page errors')
