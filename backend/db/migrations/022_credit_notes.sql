-- 022_credit_notes: goods returned against an invoice (FEATURE_PLAN.md
-- Phase 4; the idea of Billing Software mig 082). Used by:
-- src/services/creditNotes.js, src/services/ledger.js.
-- cn_no is '<series>/<yy>/<seq>': series OFFICE prints 'CN' ('CN/26/0001');
-- an SO's phone series is C<emp_id>. Amounts are the returned share of each
-- invoice line, at the invoice's own rates and discount. settle_mode
-- 'adjust' lowers the shop's balance; 'refund' gave the money back.
-- A line with restock = 1 goes back into stock (Phase 5).
IF OBJECT_ID('order_book.credit_notes') IS NULL
CREATE TABLE order_book.credit_notes (
    cn_id           INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_credit_notes PRIMARY KEY,
    company_id      NVARCHAR(30)  NOT NULL,
    cn_no           NVARCHAR(16)  NOT NULL,
    series          NVARCHAR(10)  NOT NULL,   -- 'OFFICE' or 'C<emp_id>'
    fy              SMALLINT      NOT NULL,
    seq             INT           NOT NULL,
    cn_date         DATE          NOT NULL,   -- IST business date
    invoice_id      INT           NOT NULL,
    shop_id         INT           NOT NULL,
    employee_id     INT           NULL,
    created_by_kind NVARCHAR(10)  NOT NULL,
    created_by_id   INT           NOT NULL,
    reason          NVARCHAR(10)  NOT NULL,
    settle_mode     NVARCHAR(10)  NOT NULL,
    refund_mode     NVARCHAR(10)  NULL,       -- with settle_mode 'refund'
    taxable_amount  DECIMAL(12,2) NOT NULL,
    cgst            DECIMAL(12,2) NOT NULL,
    sgst            DECIMAL(12,2) NOT NULL,
    igst            DECIMAL(12,2) NOT NULL,
    total           DECIMAL(12,2) NOT NULL,
    client_cn_id    NVARCHAR(64)  NULL,       -- offline idempotency
    device_id       NVARCHAR(64)  NULL,
    notes           NVARCHAR(500) NULL,
    status          NVARCHAR(10)  NOT NULL CONSTRAINT DF_credit_notes_status DEFAULT 'active',
    cancelled_at    DATETIME2     NULL,
    cancel_reason   NVARCHAR(200) NULL,
    receipt_token   CHAR(16)      NOT NULL,   -- public link /cn/<token>
    created_at      DATETIME2     NOT NULL CONSTRAINT DF_credit_notes_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_credit_notes_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_credit_notes_invoice FOREIGN KEY (invoice_id) REFERENCES order_book.invoices (invoice_id),
    CONSTRAINT FK_credit_notes_shop FOREIGN KEY (shop_id) REFERENCES dbo.shop_details (shop_id),
    CONSTRAINT FK_credit_notes_employee FOREIGN KEY (employee_id) REFERENCES dbo.employee_login (emp_id),
    CONSTRAINT CK_credit_notes_status CHECK (status IN ('active', 'cancelled')),
    CONSTRAINT CK_credit_notes_reason CHECK (reason IN ('damaged', 'expired', 'unsold', 'rate_diff', 'other')),
    CONSTRAINT CK_credit_notes_settle CHECK (settle_mode IN ('adjust', 'refund')),
    CONSTRAINT CK_credit_notes_refund_mode CHECK (
        (settle_mode = 'adjust' AND refund_mode IS NULL)
        OR (settle_mode = 'refund' AND refund_mode IN ('cash', 'upi', 'cheque', 'bank', 'other')))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_credit_notes_company_no')
    CREATE UNIQUE INDEX UQ_credit_notes_company_no ON order_book.credit_notes (company_id, cn_no);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_credit_notes_company_series_seq')
    CREATE UNIQUE INDEX UQ_credit_notes_company_series_seq ON order_book.credit_notes (company_id, series, fy, seq);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_credit_notes_client_id')
    CREATE UNIQUE INDEX UQ_credit_notes_client_id ON order_book.credit_notes (company_id, client_cn_id) WHERE client_cn_id IS NOT NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_credit_notes_token')
    CREATE UNIQUE INDEX UQ_credit_notes_token ON order_book.credit_notes (receipt_token);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_credit_notes_invoice')
    CREATE INDEX IX_credit_notes_invoice ON order_book.credit_notes (invoice_id);
GO
IF OBJECT_ID('order_book.credit_note_items') IS NULL
CREATE TABLE order_book.credit_note_items (
    cn_item_id      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_credit_note_items PRIMARY KEY,
    cn_id           INT           NOT NULL,
    invoice_item_id INT           NOT NULL,
    quantity        INT           NOT NULL,   -- whole boxes (or pieces without a box size)
    loose_qty       INT           NOT NULL,
    taxable_amount  DECIMAL(12,2) NOT NULL,
    tax_amount      DECIMAL(12,2) NOT NULL,
    total_price     DECIMAL(12,2) NOT NULL,
    restock         BIT           NOT NULL,
    CONSTRAINT FK_credit_note_items_cn FOREIGN KEY (cn_id) REFERENCES order_book.credit_notes (cn_id) ON DELETE CASCADE,
    CONSTRAINT FK_credit_note_items_invoice_item FOREIGN KEY (invoice_item_id) REFERENCES order_book.invoice_items (invoice_item_id)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_credit_note_items_invoice_item')
    CREATE INDEX IX_credit_note_items_invoice_item ON order_book.credit_note_items (invoice_item_id);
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
    'credit_note.create', 'credit_note.cancel'));
GO
