-- 023_stock_movements: an append-only history of every stock change
-- (FEATURE_PLAN.md Phase 5; Billing Software's stockLedger.js). Used by:
-- src/services/stock.js.
-- product_subitems.stock_qty (migration 017) stays the live figure, in
-- pieces; NULL = not tracked. Every change to it also writes one signed row
-- here, so any day can be rebuilt: closing(D) = SUM(qty) of rows dated <= D.
-- ref_type / ref_id / ref_line_id name the document (invoice + invoice_item,
-- order + order_item, credit_note + invoice_item, purchase + purchase_item);
-- reversals read these rows back, so no separate allocation table is kept.
IF OBJECT_ID('order_book.stock_movements') IS NULL
CREATE TABLE order_book.stock_movements (
    movement_id     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_stock_movements PRIMARY KEY,
    company_id      NVARCHAR(30)  NOT NULL,
    sub_item_id     INT           NOT NULL,
    batch_id        INT           NULL,       -- migration 025; NULL = unbatched (opening) stock
    qty             DECIMAL(12,3) NOT NULL,   -- signed pieces: + in, - out
    type            NVARCHAR(10)  NOT NULL,
    ref_type        NVARCHAR(15)  NULL,
    ref_id          INT           NULL,
    ref_line_id     INT           NULL,
    movement_date   DATE          NOT NULL,   -- IST business date
    created_by_kind NVARCHAR(10)  NULL,
    created_by_id   INT           NULL,
    note            NVARCHAR(200) NULL,
    created_at      DATETIME2     NOT NULL CONSTRAINT DF_stock_movements_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_stock_movements_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_stock_movements_unit FOREIGN KEY (sub_item_id) REFERENCES dbo.product_subitems (sub_item_id) ON DELETE CASCADE,
    CONSTRAINT CK_stock_movements_type CHECK (type IN ('opening', 'purchase', 'sale', 'cancel', 'return', 'adjust', 'damage'))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_stock_movements_unit_date')
    CREATE INDEX IX_stock_movements_unit_date ON order_book.stock_movements (company_id, sub_item_id, movement_date);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_stock_movements_ref')
    CREATE INDEX IX_stock_movements_ref ON order_book.stock_movements (ref_type, ref_id);
GO
-- The cost of what each invoice line took (per piece, ex-tax): frozen at
-- sale time for profit (Billing mig 078). batch_label prints the batches and
-- expiry the line came from.
IF COL_LENGTH('order_book.invoice_items', 'unit_cost') IS NULL
    ALTER TABLE order_book.invoice_items ADD unit_cost DECIMAL(12,4) NULL, batch_label NVARCHAR(100) NULL;
GO
-- New audit events. Keep in sync with EVENTS in src/lib/audit.js.
ALTER TABLE dbo.audit_logs DROP CONSTRAINT IF EXISTS CK_audit_logs_event_type;
GO
ALTER TABLE dbo.audit_logs WITH CHECK ADD CONSTRAINT CK_audit_logs_event_type CHECK (event_type IN (
    'auth.login', 'auth.locked', 'auth.register', 'auth.token_reuse',
    'admin.create', 'admin.update', 'admin.delete',
    'employee.create', 'employee.update', 'employee.toggle_active', 'employee.id_proof',
    'region.create', 'region.update', 'region.delete',
    'shop.create', 'shop.update', 'shop.delete',
    'product.save', 'product.subtype_delete',
    'order.create', 'order.deliver', 'order.cancel',
    'company.verify', 'company.set_paid', 'payment.record',
    'settings.update', 'settings.logo',
    'price_list.save', 'price_list.delete',
    'invoice.create', 'invoice.cancel', 'invoice.series_release',
    'receipt.create', 'receipt.cancel',
    'credit_note.create', 'credit_note.cancel',
    'stock.adjust'));
GO
