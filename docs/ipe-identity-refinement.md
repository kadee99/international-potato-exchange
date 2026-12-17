# Potato Street — insignia and chart refinement

Three original geometric marks were explored: Furrow (selected), Market Eyes, and Seed Stamp. The Furrow combines an asymmetric potato silhouette, two diagonal cultivated-field channels and two potato-eye cuts. It replaces the generic letter P. The identity retains ultramarine #263cc8, electric lime #e7f768, warm paper and midnight chart surface. The favicon uses the same vector geometry as the masthead.

The default chart now shows five-minute OHLC candles derived from clearly labeled synthetic executions, including pre-session context separate from session settlement and metrics. No fills are invented for gaps. Focus or hover a candle to inspect OHLC and volume. The earlier Price and Depth views remain.

Verification: local Chromium component preview rendered the candlestick visualization and exercised crash, focus inspection and mobile width; 13 candle-model assertions passed locally. Three logo alternatives were rendered in Chromium and visually compared. The full updated repository browser suite has not yet been executed against the committed integrated page. No live database or API changes.
