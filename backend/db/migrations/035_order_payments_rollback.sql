-- Rollback 035_order_payments.
IF EXISTS (SELECT 1 FROM order_book.shop_receipt_tenders WHERE mode = 'card')
    THROW 50035, 'Cannot roll back 035_order_payments: card payments exist.', 1;
GO
ALTER TABLE order_book.shop_receipt_tenders DROP CONSTRAINT IF EXISTS CK_shop_receipt_tenders_mode;
GO
ALTER TABLE order_book.shop_receipt_tenders WITH CHECK ADD CONSTRAINT CK_shop_receipt_tenders_mode
    CHECK (mode IN ('cash', 'upi', 'cheque', 'bank', 'other'));
GO
IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_shop_receipts_client_order')
    DROP INDEX IX_shop_receipts_client_order ON order_book.shop_receipts;
GO
IF COL_LENGTH('order_book.shop_receipts', 'client_order_id') IS NOT NULL
    ALTER TABLE order_book.shop_receipts DROP COLUMN client_order_id;
GO
