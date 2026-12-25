-- 034_distributors_approval (FEATURE_PLAN.md Phase 9):
-- - shop_details.distributor_id: the distributor (a type-2 outlet) that
--   supplies a shop, for the ASM's distributor sales report.
-- - Order approval: an order over company.approval_over_amount, or one that
--   takes the shop over its credit limit, waits (approval_status 'pending')
--   until an admin approves it. It cannot be invoiced or delivered before.
--   Rejecting cancels it. NULL = no approval needed.
IF COL_LENGTH('dbo.shop_details', 'distributor_id') IS NULL
    ALTER TABLE dbo.shop_details ADD distributor_id INT NULL
        CONSTRAINT FK_shop_details_distributor FOREIGN KEY REFERENCES dbo.shop_details (shop_id);
GO
IF COL_LENGTH('order_book.company', 'approval_over_amount') IS NULL
    ALTER TABLE order_book.company ADD approval_over_amount DECIMAL(12,2) NULL
        CONSTRAINT CK_company_approval_over CHECK (approval_over_amount > 0);
GO
IF COL_LENGTH('order_book.orders', 'approval_status') IS NULL
    ALTER TABLE order_book.orders ADD
        approval_status NVARCHAR(10)  NULL CONSTRAINT CK_orders_approval_status CHECK (approval_status IN ('pending', 'approved', 'rejected')),
        approval_reason NVARCHAR(200) NULL,   -- why it waited, then the admin's note
        approved_by     INT           NULL,   -- admin_login.admin_id
        approved_at     DATETIME2     NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_orders_approval_pending')
    CREATE INDEX IX_orders_approval_pending ON order_book.orders (company_id, approval_status) WHERE approval_status = 'pending';
GO
