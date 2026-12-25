-- Rollback 034_distributors_approval.
IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_orders_approval_pending')
    DROP INDEX IX_orders_approval_pending ON order_book.orders;
GO
IF COL_LENGTH('order_book.orders', 'approval_status') IS NOT NULL
BEGIN
    ALTER TABLE order_book.orders DROP CONSTRAINT CK_orders_approval_status;
    ALTER TABLE order_book.orders DROP COLUMN approval_status, approval_reason, approved_by, approved_at;
END
GO
IF COL_LENGTH('order_book.company', 'approval_over_amount') IS NOT NULL
BEGIN
    ALTER TABLE order_book.company DROP CONSTRAINT CK_company_approval_over;
    ALTER TABLE order_book.company DROP COLUMN approval_over_amount;
END
GO
IF COL_LENGTH('dbo.shop_details', 'distributor_id') IS NOT NULL
BEGIN
    ALTER TABLE dbo.shop_details DROP CONSTRAINT FK_shop_details_distributor;
    ALTER TABLE dbo.shop_details DROP COLUMN distributor_id;
END
GO
