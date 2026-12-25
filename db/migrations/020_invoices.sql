-- 020_invoices: invoices, with office and van-sale number series
-- (FEATURE_PLAN.md Phase 2). Used by: src/services/invoices.js.
-- Every invoice has an order: the office invoices a booked order; a van sale
-- creates its order (delivered on the spot) and invoice together.
-- invoice_no is '<series>/<yy>/<seq>' (src/lib/numbering.js): series OFFICE
-- prints the company prefix ('INV/26/0001'), a van series is V<emp_id>
-- ('V12/26/0001'). yy is the year the financial year starts (IST, 1 April).
-- Amounts are snapshots from src/lib/money.js; an invoice is never edited,
-- only cancelled (the number stays used).
IF OBJECT_ID('order_book.invoices') IS NULL
CREATE TABLE order_book.invoices (
    invoice_id        INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_invoices PRIMARY KEY,
    company_id        NVARCHAR(30)  NOT NULL,
    invoice_no        NVARCHAR(16)  NOT NULL,   -- GST rule 46: at most 16 characters
    series            NVARCHAR(10)  NOT NULL,   -- 'OFFICE' or 'V<emp_id>'
    fy                SMALLINT      NOT NULL,   -- 26 = FY 2026-27
    seq               INT           NOT NULL,
    invoice_date      DATE          NOT NULL,   -- IST business date
    shop_id           INT           NOT NULL,
    order_id          INT           NOT NULL,
    employee_id       INT           NULL,       -- the SO / ASM credited
    created_by_kind   NVARCHAR(10)  NOT NULL,
    created_by_id     INT           NOT NULL,
    client_invoice_id NVARCHAR(64)  NULL,       -- van sale: the device's id (idempotency)
    device_id         NVARCHAR(64)  NULL,
    supply_type       NVARCHAR(3)   NOT NULL,   -- B2B when the buyer has a GSTIN
    place_of_supply   CHAR(2)       NULL,
    is_interstate     BIT           NOT NULL,
    gst_applied       BIT           NOT NULL,   -- GST was on for this invoice; kept if GST is later turned off
    buyer_name        NVARCHAR(100) NULL,
    buyer_gstin       NVARCHAR(15)  NULL,
    buyer_address     NVARCHAR(250) NULL,
    buyer_state       CHAR(2)       NULL,
    subtotal          DECIMAL(12,2) NOT NULL,
    discount_amount   DECIMAL(12,2) NOT NULL,
    taxable_amount    DECIMAL(12,2) NOT NULL,
    cgst              DECIMAL(12,2) NOT NULL,
    sgst              DECIMAL(12,2) NOT NULL,
    igst              DECIMAL(12,2) NOT NULL,
    charges           NVARCHAR(MAX) NULL,       -- JSON [{ name, amount, tax_rate, tax }]
    charges_amount    DECIMAL(12,2) NOT NULL,   -- charges with their tax
    round_off         DECIMAL(6,2)  NOT NULL,
    total             DECIMAL(12,2) NOT NULL,
    client_total      DECIMAL(12,2) NULL,       -- van sale: what the device printed, when it differs
    status            NVARCHAR(10)  NOT NULL CONSTRAINT DF_invoices_status DEFAULT 'active',
    cancelled_at      DATETIME2     NULL,
    cancel_reason     NVARCHAR(200) NULL,
    receipt_token     CHAR(16)      NOT NULL,   -- public link /i/<token> (Phase 3)
    printed_at        DATETIME2     NULL,
    created_at        DATETIME2     NOT NULL CONSTRAINT DF_invoices_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_invoices_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_invoices_shop FOREIGN KEY (shop_id) REFERENCES dbo.shop_details (shop_id),
    CONSTRAINT FK_invoices_order FOREIGN KEY (order_id) REFERENCES order_book.orders (order_id),
    CONSTRAINT FK_invoices_employee FOREIGN KEY (employee_id) REFERENCES dbo.employee_login (emp_id),
    CONSTRAINT CK_invoices_status CHECK (status IN ('active', 'cancelled')),
    CONSTRAINT CK_invoices_supply_type CHECK (supply_type IN ('B2B', 'B2C'))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_invoices_company_no')
    CREATE UNIQUE INDEX UQ_invoices_company_no ON order_book.invoices (company_id, invoice_no);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_invoices_company_series_seq')
    CREATE UNIQUE INDEX UQ_invoices_company_series_seq ON order_book.invoices (company_id, series, fy, seq);
GO
-- An order has at most one active invoice (cancel, then re-issue).
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_invoices_active_order')
    CREATE UNIQUE INDEX UQ_invoices_active_order ON order_book.invoices (order_id) WHERE status = 'active';
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_invoices_client_id')
    CREATE UNIQUE INDEX UQ_invoices_client_id ON order_book.invoices (company_id, client_invoice_id) WHERE client_invoice_id IS NOT NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_invoices_receipt_token')
    CREATE UNIQUE INDEX UQ_invoices_receipt_token ON order_book.invoices (receipt_token);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_invoices_company_date')
    CREATE INDEX IX_invoices_company_date ON order_book.invoices (company_id, invoice_date);
GO
-- The lines as invoiced (the same snapshot as order_items).
IF OBJECT_ID('order_book.invoice_items') IS NULL
CREATE TABLE order_book.invoice_items (
    invoice_item_id INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_invoice_items PRIMARY KEY,
    invoice_id      INT           NOT NULL,
    order_item_id   INT           NULL,
    product_id      INT           NULL,
    sub_item_id     INT           NULL,
    product_name    NVARCHAR(100) NULL,
    measuring_unit  NVARCHAR(50)  NULL,
    available_unit  DECIMAL(10,2) NULL,
    mrp             DECIMAL(10,2) NULL,
    quantity        INT           NOT NULL,
    loose_qty       INT           NOT NULL,
    qty_per_box     INT           NULL,
    price           DECIMAL(10,2) NOT NULL,
    list_price      DECIMAL(10,2) NULL,
    discount_pct    DECIMAL(5,2)  NOT NULL,
    discount_amount DECIMAL(12,2) NOT NULL,   -- all ₹ off this line
    tax_rate        DECIMAL(5,2)  NULL,
    hsn_code        NVARCHAR(8)   NULL,
    taxable_amount  DECIMAL(12,2) NOT NULL,
    tax_amount      DECIMAL(12,2) NOT NULL,
    total_price     DECIMAL(12,2) NOT NULL,
    CONSTRAINT FK_invoice_items_invoice FOREIGN KEY (invoice_id) REFERENCES order_book.invoices (invoice_id),
    CONSTRAINT FK_invoice_items_product FOREIGN KEY (product_id) REFERENCES dbo.products (product_id),
    CONSTRAINT FK_invoice_items_unit FOREIGN KEY (sub_item_id) REFERENCES dbo.product_subitems (sub_item_id) ON DELETE SET NULL
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_invoice_items_invoice')
    CREATE INDEX IX_invoice_items_invoice ON order_book.invoice_items (invoice_id);
GO
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_orders_invoice')
    ALTER TABLE order_book.orders WITH CHECK ADD CONSTRAINT FK_orders_invoice
        FOREIGN KEY (invoice_id) REFERENCES order_book.invoices (invoice_id);
GO
-- One phone per van series, so two devices can never print the same number
-- offline. GET /api/invoices/series binds it; the admin can release it.
IF OBJECT_ID('order_book.invoice_series') IS NULL
CREATE TABLE order_book.invoice_series (
    company_id  NVARCHAR(30) NOT NULL,
    employee_id INT          NOT NULL,
    device_id   NVARCHAR(64) NOT NULL,
    bound_at    DATETIME2    NOT NULL CONSTRAINT DF_invoice_series_bound_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_invoice_series PRIMARY KEY (company_id, employee_id),
    CONSTRAINT FK_invoice_series_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_invoice_series_employee FOREIGN KEY (employee_id) REFERENCES dbo.employee_login (emp_id)
);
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
    'invoice.create', 'invoice.cancel', 'invoice.series_release'));
GO
