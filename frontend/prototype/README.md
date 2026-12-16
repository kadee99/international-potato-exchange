# IPE GUI prototype

From the repository root run `python -m http.server 8000 --directory frontend` and open `http://localhost:8000/prototype/`. Serve the frontend parent so the Day 1 market module resolves correctly.

The prototype displays a simulated market with a crash/reset control, illustrative order book, executed-trade chart and order preview. No API calls or real orders occur. The warehouse and shipment screens are marked planned. Backend integration and the production UI remain follow-up work.
