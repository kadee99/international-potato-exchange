from pathlib import Path
from playwright.sync_api import sync_playwright
import os
url=os.environ.get('IPE_URL','https://ipe.test/prototype/')
root=Path(__file__).resolve().parents[1]
with sync_playwright() as p:
    browser=p.chromium.launch(executable_path=os.environ.get('CHROMIUM_PATH','/usr/bin/chromium'),args=['--no-sandbox'])
    page=browser.new_page(viewport={'width':1440,'height':1000},device_scale_factor=1)
    errors=[]
    page.on('pageerror',lambda e:errors.append(str(e)))
    def load():
        if os.environ.get('IPE_URL'):
            page.goto(url)
        else:
            html=(root/'prototype/index.html').read_text()
            css=(root/'prototype/styles.css').read_text() if (root/'prototype/styles.css').exists() else ''
            js=(root/'prototype/app.js').read_text() if (root/'prototype/app.js').exists() else ''
            model=(root/'js/market-model.mjs').read_text().replace('export function','function')
            js=js.replace('import { demoScenario } from "../js/market-model.mjs";','')
            history=(root/'prototype/history.mjs').read_text().replace('export function','function')
            js=js.replace('import { historicalCandles, candleMarkup, inspectCandle } from "./history.mjs";','')
            experience=(root/'prototype/experience.mjs').read_text().replace('export function','function')
            js=js.replace('import { installExperience } from "./experience.mjs";','')
            model=model+'\n'+history+'\n'+experience
            html=html.replace('<link rel="stylesheet" href="styles.css">','<style>'+css+'</style>').replace('<script type="module" src="app.js"></script>','<script type="module">'+model+'\n'+js+'</script>')
            page.set_content(html,wait_until='load')
    load()
    page.locator('#lastPrice').wait_for()
    assert page.locator('#lastPrice').inner_text()=='80.00', 'baseline must be 80.00'
    page.locator('#bellOpen').click()
    assert 'Opening bell' in page.locator('#ipeDialog').inner_text()
    page.keyboard.press('Escape')
    assert not page.locator('#ipeDialog').is_visible()
    page.locator('#release').click()
    assert page.locator('#lastPrice').inner_text()=='80.00', 'an offer alone must not change last price'
    assert '10,000' in page.locator('#asks').inner_text()
    page.locator('#wireOpen').click()
    assert '10,000 kg' in page.locator('#ipeDialog').inner_text()
    assert '62.5%' not in page.locator('#ipeDialog').inner_text()
    page.keyboard.press('Escape')
    page.locator('#release').click()
    assert page.locator('#lastPrice').inner_text()=='30.00'
    assert page.locator('#change').inner_text()=='−62.5%'
    assert '700' in page.locator('#volume').inner_text()
    assert '44.29' in page.locator('#vwap').inner_text()
    assert '9,500' in page.locator('#asks').inner_text()
    page.locator('#wireOpen').click()
    assert page.locator('#ipeDialog .wire-item').count()==3
    assert '62.5%' in page.locator('#ipeDialog').inner_text()
    page.keyboard.press('Escape')
    page.locator('#certificateOpen').click()
    assert '15,000.00' in page.locator('#ipeDialog').inner_text()
    assert 'NOT SETTLED' in page.locator('#ipeDialog').inner_text()
    page.keyboard.press('Escape')
    assert page.locator('[data-candle]').count()==14
    assert 'C 30.00' in page.locator('#candleInfo').inner_text()
    page.locator('[data-candle="0"]').focus()
    assert 'O 72.00' in page.locator('#candleInfo').inner_text()
    page.locator('#priceTab').click()
    markers=page.locator('#chart circle').evaluate_all('(nodes)=>nodes.map(n=>Number(n.getAttribute("cy")))')
    assert len(markers)==2 and all(35<=y<=235 for y in markers), 'price markers outside plot'
    assert markers[0]<markers[1], 'declining price must move downward' 
    page.locator('#sell').click()
    page.locator('#qty').fill('250')
    page.locator('#limit').fill('31.25')
    assert '7,812.50' in page.locator('#estimate').inner_text()
    page.locator('#preview').click()
    assert 'SELL' in page.locator('#notice').inner_text() and 'No order submitted' in page.locator('#notice').inner_text()
    page.locator('#qty').fill('0')
    assert page.locator('#preview').is_disabled()
    page.locator('#qty').fill('200')
    page.locator('#depthTab').click()
    assert page.locator('#chartTitle').inner_text()=='Displayed market depth'
    page.locator('#priceTab').click()
    assert page.locator('#chartTitle').inner_text()=='Executed price'
    page.locator('#reset').click()
    assert page.locator('#lastPrice').inner_text()=='80.00'
    assert page.locator('#reset').is_disabled()
    page.locator('#certificateOpen').click()
    assert '16,000.00' in page.locator('#ipeDialog').inner_text()
    assert 'demo-002' not in page.locator('#ipeDialog').inner_text()
    page.keyboard.press('Escape')
    assert not errors,errors
    out=os.environ.get('IPE_SCREENSHOTS')
    if out:
        page.locator('#buy').click();page.locator('#limit').fill('80')
        page.screenshot(path=str(Path(out)/'ipe-terminal-desktop.png'),full_page=True,animations='disabled')
        page.locator('#release').click(); page.locator('#release').click()
        page.screenshot(path=str(Path(out)/'ipe-terminal-crash.png'),full_page=True,animations='disabled')
    page.set_viewport_size({'width':390,'height':844})
    load()
    assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), 'mobile overflows'
    page.locator('#release').click();page.locator('#release').click()
    assert page.locator('#lastPrice').inner_text()=='30.00'
    assert not errors,errors
    page.locator('#certificateOpen').click()
    assert page.locator('#ipeDialog').evaluate('e=>e.scrollWidth<=e.clientWidth+1')
    page.keyboard.press('Escape')
    if out: page.screenshot(path=str(Path(out)/'ipe-terminal-mobile.png'),full_page=True,animations='disabled')
    browser.close()
print('PASS: browser scenario, market invariants, order preview, chart modes, reset, mobile layout and no JS errors')
