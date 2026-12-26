-- Rollback 037_perf_indexes.
DROP INDEX IF EXISTS IX_invoices_company_shop ON order_book.invoices;
GO
DROP INDEX IF EXISTS IX_invoices_company_employee_date ON order_book.invoices;
GO
DROP INDEX IF EXISTS IX_shop_receipts_company_date ON order_book.shop_receipts;
GO
DROP INDEX IF EXISTS IX_credit_notes_company_shop ON order_book.credit_notes;
GO
DROP INDEX IF EXISTS IX_orders_invoice ON order_book.orders;
GO
