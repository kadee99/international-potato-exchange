"""Serve the actual ES modules through Playwright, without bundling or a server.

Set IPE_URL to a running instance for an ordinary HTTP integration test.
Otherwise the browser receives the exact repository files at a private test
origin. Module loading, MIME types and import paths are still exercised.
"""
from pathlib import Path
from urllib.parse import urlparse, unquote
import mimetypes
import os

ROOT=Path(__file__).resolve().parents[1]
ORIGIN='https://ipe.test'

def load(page):
    url=os.environ.get('IPE_URL')
    if url:
        page.goto(url,wait_until='load')
    else:
        def respond(route):
            path=unquote(urlparse(route.request.url).path)
            if path.endswith('/'):
                path+='index.html'
            file=(ROOT/path.lstrip('/')).resolve()
            if not file.is_relative_to(ROOT) or not file.is_file():
                route.fulfill(status=404,body='Not found')
                return
            mime='text/javascript' if file.suffix in ('.mjs','.js') else mimetypes.guess_type(file.name)[0]
            route.fulfill(status=200,body=file.read_bytes(),content_type=mime or 'application/octet-stream')
        page.unroute(ORIGIN+'/**')
        page.route(ORIGIN+'/**',respond)
        page.goto(ORIGIN+'/prototype/',wait_until='load')
    page.wait_for_function("document.getElementById('lastPrice').textContent === '$80.00'")
