-- 035_order_payments: payment taken with an order or at its delivery.
-- A receipt may name the order it was taken for (client_order_id = the app's
-- localOrderId, known even before the order syncs). An order's paid amount
-- is the sum of its active receipts; what is left is the shop's credit.
-- Card joins the tender modes (as Billing Software has it).
IF COL_LENGTH('order_book.shop_receipts', 'client_order_id') IS NULL
    ALTER TABLE order_book.shop_receipts ADD client_order_id NVARCHAR(64) NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_shop_receipts_client_order')
    CREATE INDEX IX_shop_receipts_client_order ON order_book.shop_receipts (company_id, client_order_id) WHERE client_order_id IS NOT NULL;
GO
ALTER TABLE order_book.shop_receipt_tenders DROP CONSTRAINT IF EXISTS CK_shop_receipt_tenders_mode;
GO
ALTER TABLE order_book.shop_receipt_tenders WITH CHECK ADD CONSTRAINT CK_shop_receipt_tenders_mode
    CHECK (mode IN ('cash', 'upi', 'card', 'cheque', 'bank', 'other'));
GO
