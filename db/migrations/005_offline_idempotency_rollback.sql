-- Rollback 005_offline_idempotency.
DROP INDEX IF EXISTS UQ_orders_company_client_order_id ON order_book.orders;
GO
DROP INDEX IF EXISTS UQ_employee_location_emp_client_visit_id ON dbo.employee_location;
GO
IF COL_LENGTH('order_book.orders', 'client_order_id') IS NOT NULL
    ALTER TABLE order_book.orders DROP COLUMN client_order_id;
GO
IF COL_LENGTH('dbo.employee_location', 'client_visit_id') IS NOT NULL
    ALTER TABLE dbo.employee_location DROP COLUMN client_visit_id;
GO
