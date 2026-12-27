# Inventory and logistics

Load the seed data before the inventory triggers. The seed includes completed shipments. New shipments start as pending and change status through shipment events.

The inventory procedures reserve and release stock, transfer ownership within a warehouse, and record shipment events. Settlement calls `sp_transfer_ownership` inside its transaction.
