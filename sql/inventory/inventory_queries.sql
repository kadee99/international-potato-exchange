a-- Q1 Warehouse utilization, fullest first
SELECT * FROM v_warehouse_utilization ORDER BY used_pct DESC;

-- Q2 Stock held by each trader per variety
SELECT t.name AS trader, v.name AS variety,
       SUM(l.available_kg) AS available_kg, SUM(l.reserved_kg) AS reserved_kg
  FROM inventory_lot l JOIN trader t ON t.trader_id = l.owner_id
  JOIN potato_variety v USING (variety_id)
 GROUP BY t.trader_id, t.name, v.variety_id, v.name;

-- Q3 Warehouses fuller than the average warehouse
SELECT name, used_pct FROM v_warehouse_utilization
 WHERE used_pct > (SELECT AVG(used_pct) FROM v_warehouse_utilization);

-- Q4 Trades not yet fully shipped
SELECT tr.trade_id, tr.quantity_kg AS traded_kg,
       COALESCE(SUM(s.quantity_kg),0) AS allocated_kg,
       tr.quantity_kg - COALESCE(SUM(s.quantity_kg),0) AS unallocated_kg
  FROM trade tr LEFT JOIN shipment s ON s.trade_id = tr.trade_id AND s.status <> 'CANCELLED'
 GROUP BY tr.trade_id, tr.quantity_kg
HAVING unallocated_kg > 0;

-- Q5 Shipments still in progress
SELECT * FROM v_shipment_latest WHERE status NOT IN ('DELIVERED','CANCELLED');

-- Q6 Average hours from dispatch to delivery
SELECT ROUND(AVG(TIMESTAMPDIFF(MINUTE, d.occurred_at, a.occurred_at))/60, 2) AS avg_hours
  FROM shipment_event d JOIN shipment_event a
    ON a.shipment_id = d.shipment_id AND a.event_type = 'DELIVERED'
 WHERE d.event_type = 'DISPATCHED';
