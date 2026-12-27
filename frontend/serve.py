"""Local classroom server. Run from a checkout containing all IPE modules."""
import os
import sys
from pathlib import Path

from flask import abort, redirect, request, send_from_directory
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parent
BACKEND = ROOT.parent / "backend"
sys.path.insert(0, str(BACKEND))
load_dotenv(BACKEND / ".env")
from ipe_backend import create_app

os.environ["CORS_ORIGINS"] = "http://127.0.0.1:5000"
app = create_app()
app.config["TRUSTED_HOSTS"] = ["127.0.0.1", "localhost"]


@app.before_request
def local_only():
    if request.method not in ("GET", "HEAD") and (
        request.headers.get("Origin") != request.host_url.rstrip("/") or not request.is_json
    ):
        abort(403)


@app.after_request
def private_data(response):
    if request.path.startswith("/api/"):
        response.headers["Cache-Control"] = "no-store"
    response.headers["Content-Security-Policy"] = "frame-ancestors 'none'"
    return response


@app.get("/")
def home():
    return redirect("/prototype/exchange.html")


@app.get("/prototype/")
def replay():
    return send_from_directory(ROOT / "prototype", "index.html")


@app.get("/<folder>/<path:name>")
def assets(folder, name):
    if folder not in ("prototype", "js") or Path(name).suffix not in (".js", ".mjs", ".html", ".css", ".svg"):
        abort(404)
    return send_from_directory(ROOT / folder, name)


@app.get("/api/desk/lots/<int:owner>/<int:variety>")
def lots(owner, variety):
    with app.extensions["order_service"].db.connection() as conn, conn.cursor() as cur:
        cur.execute("""SELECT l.lot_id, w.name, l.available_kg
                       FROM inventory_lot l JOIN warehouse w USING (warehouse_id)
                       WHERE l.owner_id=%s AND l.variety_id=%s AND l.available_kg>0
                       ORDER BY l.lot_id""", (owner, variety))
        return list(cur.fetchall())


if __name__ == "__main__":
    app.run(host="127.0.0.1", port=5000, debug=False)
