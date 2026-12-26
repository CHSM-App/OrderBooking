-- 037_perf_indexes: indexes for the filters the lists and the ledger use.
-- A shop's invoices (ledger, shop account, portal) and an SO's invoices,
-- newest first; the company's receipts by date (receipt list); a shop's
-- credit notes (ledger); and orders.invoice_id (ledger: orders not invoiced).
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_invoices_company_shop')
    CREATE INDEX IX_invoices_company_shop ON order_book.invoices (company_id, shop_id, invoice_date);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_invoices_company_employee_date')
    CREATE INDEX IX_invoices_company_employee_date ON order_book.invoices (company_id, employee_id, invoice_date);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_shop_receipts_company_date')
    CREATE INDEX IX_shop_receipts_company_date ON order_book.shop_receipts (company_id, receipt_date);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_credit_notes_company_shop')
    CREATE INDEX IX_credit_notes_company_shop ON order_book.credit_notes (company_id, shop_id);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_orders_invoice')
    CREATE INDEX IX_orders_invoice ON order_book.orders (invoice_id) WHERE invoice_id IS NOT NULL;
GO
