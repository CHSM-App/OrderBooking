-- 024_purchases: bills from suppliers (FEATURE_PLAN.md Phase 5; Billing
-- Software mig 034 and vendorBillMath). Used by: src/services/purchases.js.
-- Lines are entered like order lines (boxes + loose pieces, a rate per box,
-- a % discount, an exclusive GST rate) and priced by src/lib/money.js.
-- free_qty (scheme goods, in pieces) is received but costs nothing.
-- Suppliers are the distinct names on the bills (no supplier table).
-- An edit or delete reverses the bill's stock first; deleted bills keep their
-- row (deleted_at) so the stock history still points somewhere.
IF OBJECT_ID('order_book.purchase_bills') IS NULL
CREATE TABLE order_book.purchase_bills (
    purchase_id     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_purchase_bills PRIMARY KEY,
    company_id      NVARCHAR(30)  NOT NULL,
    supplier_name   NVARCHAR(100) NOT NULL,
    supplier_gstin  NVARCHAR(15)  NULL,
    supplier_state  CHAR(2)       NULL,       -- from the GSTIN
    bill_no         NVARCHAR(30)  NOT NULL,   -- the supplier's number
    bill_date       DATE          NOT NULL,
    subtotal        DECIMAL(12,2) NOT NULL,
    discount_amount DECIMAL(12,2) NOT NULL,
    taxable_amount  DECIMAL(12,2) NOT NULL,
    cgst            DECIMAL(12,2) NOT NULL,
    sgst            DECIMAL(12,2) NOT NULL,
    igst            DECIMAL(12,2) NOT NULL,
    round_off       DECIMAL(6,2)  NOT NULL,
    total           DECIMAL(12,2) NOT NULL,
    itc_eligible    BIT           NOT NULL CONSTRAINT DF_purchase_bills_itc DEFAULT 1,   -- GST claimable: not a cost
    payment_status  NVARCHAR(10)  NOT NULL CONSTRAINT DF_purchase_bills_pay DEFAULT 'unpaid',
    amount_paid     DECIMAL(12,2) NOT NULL CONSTRAINT DF_purchase_bills_paid DEFAULT 0,
    notes           NVARCHAR(500) NULL,
    created_by_kind NVARCHAR(10)  NOT NULL,
    created_by_id   INT           NOT NULL,
    created_at      DATETIME2     NOT NULL CONSTRAINT DF_purchase_bills_created_at DEFAULT SYSUTCDATETIME(),
    updated_at      DATETIME2     NULL,
    deleted_at      DATETIME2     NULL,
    CONSTRAINT FK_purchase_bills_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT CK_purchase_bills_pay CHECK (payment_status IN ('unpaid', 'partial', 'paid'))
);
GO
-- One bill number per supplier (a second entry of the same bill is a mistake).
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_purchase_bills_supplier_no')
    CREATE UNIQUE INDEX UQ_purchase_bills_supplier_no ON order_book.purchase_bills (company_id, supplier_name, bill_no)
        WHERE deleted_at IS NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_purchase_bills_company_date')
    CREATE INDEX IX_purchase_bills_company_date ON order_book.purchase_bills (company_id, bill_date);
GO
IF OBJECT_ID('order_book.purchase_bill_items') IS NULL
CREATE TABLE order_book.purchase_bill_items (
    purchase_item_id INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_purchase_bill_items PRIMARY KEY,
    purchase_id      INT           NOT NULL,
    product_id       INT           NULL,
    sub_item_id      INT           NULL,
    product_name     NVARCHAR(100) NULL,
    quantity         INT           NOT NULL,   -- boxes (or pieces without a box size)
    loose_qty        INT           NOT NULL,
    qty_per_box      INT           NULL,
    free_qty         INT           NOT NULL,   -- pieces
    rate             DECIMAL(10,2) NOT NULL,   -- per box, ex-GST
    discount_pct     DECIMAL(5,2)  NOT NULL,
    tax_rate         DECIMAL(5,2)  NULL,
    hsn_code         NVARCHAR(8)   NULL,
    taxable_amount   DECIMAL(12,2) NOT NULL,
    tax_amount       DECIMAL(12,2) NOT NULL,
    total_price      DECIMAL(12,2) NOT NULL,
    batch_no         NVARCHAR(30)  NULL,
    mfg_date         DATE          NULL,
    expiry_date      DATE          NULL,
    batch_id         INT           NULL,       -- migration 025
    CONSTRAINT FK_purchase_bill_items_bill FOREIGN KEY (purchase_id) REFERENCES order_book.purchase_bills (purchase_id) ON DELETE CASCADE,
    CONSTRAINT FK_purchase_bill_items_unit FOREIGN KEY (sub_item_id) REFERENCES dbo.product_subitems (sub_item_id) ON DELETE SET NULL
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_purchase_bill_items_unit')
    CREATE INDEX IX_purchase_bill_items_unit ON order_book.purchase_bill_items (sub_item_id);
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
    'stock.adjust',
    'purchase.create', 'purchase.update', 'purchase.delete'));
GO
