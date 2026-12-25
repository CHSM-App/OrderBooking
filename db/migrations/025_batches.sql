-- 025_batches: stock in lots with a cost, batch no. and expiry (FEATURE_PLAN.md
-- Phase 5; Billing Software mig 079-081, plus mfg/expiry dates). Used by:
-- src/services/stock.js, src/services/purchases.js.
-- product_subitems.stock_qty stays the total. Batches split it by purchase;
-- stock_qty - SUM(open qty_remaining) is unbatched (opening) stock, the
-- oldest, taken first. Then batches go first-expiry-first-out (FEFO).
-- Only companies with batch tracking on create batches; reversals follow the
-- movement rows whatever the switch says now.
IF OBJECT_ID('order_book.stock_batches') IS NULL
CREATE TABLE order_book.stock_batches (
    batch_id      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_stock_batches PRIMARY KEY,
    company_id    NVARCHAR(30)  NOT NULL,
    sub_item_id   INT           NOT NULL,
    batch_no      NVARCHAR(30)  NOT NULL,
    mfg_date      DATE          NULL,
    expiry_date   DATE          NULL,
    unit_cost     DECIMAL(12,4) NULL,         -- per piece, ex-GST when GST is claimable
    qty_received  DECIMAL(12,3) NOT NULL,
    qty_remaining DECIMAL(12,3) NOT NULL,
    purchase_id   INT           NULL,
    created_at    DATETIME2     NOT NULL CONSTRAINT DF_stock_batches_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_stock_batches_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_stock_batches_unit FOREIGN KEY (sub_item_id) REFERENCES dbo.product_subitems (sub_item_id) ON DELETE CASCADE,
    CONSTRAINT FK_stock_batches_purchase FOREIGN KEY (purchase_id) REFERENCES order_book.purchase_bills (purchase_id)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_stock_batches_unit')
    CREATE INDEX IX_stock_batches_unit ON order_book.stock_batches (company_id, sub_item_id, expiry_date);
GO
-- Movements point at their batch. (A unit's delete cascades to both its
-- movements and its batches.) purchase_bill_items.batch_id has no constraint:
-- a unit is hard-deleted, and the purchase line must outlive its batch.
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_stock_movements_batch')
    ALTER TABLE order_book.stock_movements WITH CHECK ADD CONSTRAINT FK_stock_movements_batch
        FOREIGN KEY (batch_id) REFERENCES order_book.stock_batches (batch_id);
GO
