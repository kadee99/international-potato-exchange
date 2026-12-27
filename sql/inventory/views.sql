CREATE OR REPLACE VIEW v_warehouse_utilization AS
SELECT w.warehouse_id, w.name, w.capacity_kg,
       COALESCE(SUM(l.available_kg + l.reserved_kg),0) AS used_kg,
       ROUND(100 * COALESCE(SUM(l.available_kg + l.reserved_kg),0) / w.capacity_kg, 2) AS used_pct
  FROM warehouse w LEFT JOIN inventory_lot l USING (warehouse_id)
 GROUP BY w.warehouse_id, w.name, w.capacity_kg;

CREATE OR REPLACE VIEW v_shipment_latest AS
SELECT s.shipment_id, s.trade_id, s.quantity_kg, s.status, e.event_type, e.occurred_at
  FROM shipment s
  LEFT JOIN (SELECT shipment_id, event_type, occurred_at,
                    ROW_NUMBER() OVER (PARTITION BY shipment_id
                                       ORDER BY occurred_at DESC, event_id DESC) AS rn
               FROM shipment_event) e ON e.shipment_id = s.shipment_id AND e.rn = 1;

