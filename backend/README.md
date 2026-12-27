# Backend (`backend/`)

**Owner:** Ali Rehan (`feature/order-engine`)

Flask + PyMySQL REST API integrating the order engine, deterministic price-time matching, cancellation, and market read endpoints with MySQL 8 (InnoDB). All prices and wallet amounts are simulated USD (`DECIMAL(10,2)` / `DECIMAL(12,2)`); `priceMinor` / `price_minor` fields are exact integer USD cents with no currency conversion.

## Setup
```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r backend\requirements.txt
Copy-Item backend\.env.example backend\.env
# Edit backend\.env with local MySQL credentials (never commit .env)
```

## Run
```powershell
$env:PYTHONPATH = "backend"
python backend\app.py
```

Server defaults to `http://127.0.0.1:5000`. Health check: `GET /api/health`.

## Structure
- `app.py` — server entrypoint
- `ipe_backend/config.py` — environment settings
- `ipe_backend/db.py` — MySQL 8 InnoDB connection manager (UTC, strict SQL mode, error mapping)
- `ipe_backend/validation.py` — strict `Decimal` and UTC input validation
- `ipe_backend/matching.py` — pure deterministic price-time priority matching planner
- `ipe_backend/services.py` — transactional DB service layer calling SQL procedures and `settle_trade`
- `ipe_backend/routes.py` — Flask `/api/*` REST endpoints

Full endpoint specs and contracts: [docs/order-engine.md](../docs/order-engine.md).
