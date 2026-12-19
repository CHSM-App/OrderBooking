-- 005_offline_idempotency: client-generated ids for offline writes.
-- Why: the app retries queued orders/visits after reconnecting; without a key
-- a retry after a lost response created a duplicate order.
-- Used by: src/services/orders.js (client_order_id = app's localOrderId, a
-- UUID) and src/services/locations.js (client_visit_id = app's localId).
-- A repeat with the same key returns the existing row (HTTP 200).
IF COL_LENGTH('order_book.orders', 'client_order_id') IS NULL
    ALTER TABLE order_book.orders ADD client_order_id NVARCHAR(64) NULL;
GO
IF COL_LENGTH('dbo.employee_location', 'client_visit_id') IS NULL
    ALTER TABLE dbo.employee_location ADD client_visit_id NVARCHAR(64) NULL;
GO
-- Unique only when present: old rows and online-only writes have none.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_orders_company_client_order_id')
    CREATE UNIQUE INDEX UQ_orders_company_client_order_id
        ON order_book.orders (company_id, client_order_id) WHERE client_order_id IS NOT NULL;
GO
-- employee_location has no company_id; ids are unique per employee.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_employee_location_emp_client_visit_id')
    CREATE UNIQUE INDEX UQ_employee_location_emp_client_visit_id
        ON dbo.employee_location (emp_id, client_visit_id) WHERE client_visit_id IS NOT NULL;
GO
