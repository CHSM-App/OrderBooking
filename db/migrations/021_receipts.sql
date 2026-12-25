-- 021_receipts: money collected from shops (FEATURE_PLAN.md Phase 4). Used
-- by: src/services/receipts.js, src/services/ledger.js. Named apart from
-- order_book.payments, which holds subscription payments.
-- receipt_no is '<series>/<yy>/<seq>' (src/lib/numbering.js): series OFFICE
-- prints 'RCPT' ('RCPT/26/0001'); an SO's phone series is R<emp_id>
-- ('R12/26/0001'), bound to one phone with the van series.
-- A shop's balance is never stored: opening balance + active invoices -
-- active receipts - adjusted credit notes (ledger.js). A bounced cheque is a
-- cancelled receipt (reason 'bounced'); the number stays used.
IF OBJECT_ID('order_book.shop_receipts') IS NULL
CREATE TABLE order_book.shop_receipts (
    receipt_id        INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_shop_receipts PRIMARY KEY,
    company_id        NVARCHAR(30)  NOT NULL,
    receipt_no        NVARCHAR(16)  NOT NULL,
    series            NVARCHAR(10)  NOT NULL,   -- 'OFFICE' or 'R<emp_id>'
    fy                SMALLINT      NOT NULL,
    seq               INT           NOT NULL,
    receipt_date      DATE          NOT NULL,   -- IST business date
    shop_id           INT           NOT NULL,
    employee_id       INT           NULL,       -- the SO who collected it
    collected_by_kind NVARCHAR(10)  NOT NULL,
    collected_by_id   INT           NOT NULL,
    total             DECIMAL(12,2) NOT NULL,   -- the sum of its tenders
    client_receipt_id NVARCHAR(64)  NULL,       -- offline idempotency
    device_id         NVARCHAR(64)  NULL,
    notes             NVARCHAR(500) NULL,
    status            NVARCHAR(10)  NOT NULL CONSTRAINT DF_shop_receipts_status DEFAULT 'active',
    cancelled_at      DATETIME2     NULL,
    cancel_reason     NVARCHAR(200) NULL,
    receipt_token     CHAR(16)      NOT NULL,   -- public link /r/<token>
    created_at        DATETIME2     NOT NULL CONSTRAINT DF_shop_receipts_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_shop_receipts_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_shop_receipts_shop FOREIGN KEY (shop_id) REFERENCES dbo.shop_details (shop_id),
    CONSTRAINT FK_shop_receipts_employee FOREIGN KEY (employee_id) REFERENCES dbo.employee_login (emp_id),
    CONSTRAINT CK_shop_receipts_status CHECK (status IN ('active', 'cancelled')),
    CONSTRAINT CK_shop_receipts_total CHECK (total > 0)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_shop_receipts_company_no')
    CREATE UNIQUE INDEX UQ_shop_receipts_company_no ON order_book.shop_receipts (company_id, receipt_no);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_shop_receipts_company_series_seq')
    CREATE UNIQUE INDEX UQ_shop_receipts_company_series_seq ON order_book.shop_receipts (company_id, series, fy, seq);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_shop_receipts_client_id')
    CREATE UNIQUE INDEX UQ_shop_receipts_client_id ON order_book.shop_receipts (company_id, client_receipt_id) WHERE client_receipt_id IS NOT NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_shop_receipts_token')
    CREATE UNIQUE INDEX UQ_shop_receipts_token ON order_book.shop_receipts (receipt_token);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_shop_receipts_shop')
    CREATE INDEX IX_shop_receipts_shop ON order_book.shop_receipts (company_id, shop_id, receipt_date);
GO
-- A split payment is several tenders (cash + UPI...).
IF OBJECT_ID('order_book.shop_receipt_tenders') IS NULL
CREATE TABLE order_book.shop_receipt_tenders (
    tender_id   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_shop_receipt_tenders PRIMARY KEY,
    receipt_id  INT           NOT NULL,
    mode        NVARCHAR(10)  NOT NULL,
    amount      DECIMAL(12,2) NOT NULL,
    reference   NVARCHAR(40)  NULL,   -- UTR / cheque number
    cheque_date DATE          NULL,
    CONSTRAINT FK_shop_receipt_tenders_receipt FOREIGN KEY (receipt_id) REFERENCES order_book.shop_receipts (receipt_id) ON DELETE CASCADE,
    CONSTRAINT CK_shop_receipt_tenders_mode CHECK (mode IN ('cash', 'upi', 'cheque', 'bank', 'other')),
    CONSTRAINT CK_shop_receipt_tenders_amount CHECK (amount > 0)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_shop_receipt_tenders_receipt')
    CREATE INDEX IX_shop_receipt_tenders_receipt ON order_book.shop_receipt_tenders (receipt_id);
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
    'receipt.create', 'receipt.cancel'));
GO
