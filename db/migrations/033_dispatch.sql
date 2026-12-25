-- 033_dispatch: a vehicle's round of invoices and how each delivery went
-- (FEATURE_PLAN.md Phase 9). Used by: src/services/dispatch.js.
-- An invoice short-delivered or refused gets a credit note for what came
-- back (Phase 4), restocked. An invoice not reached can ride in a later dispatch.
IF OBJECT_ID('order_book.dispatches') IS NULL
CREATE TABLE order_book.dispatches (
    dispatch_id   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_dispatches PRIMARY KEY,
    company_id    NVARCHAR(30)  NOT NULL,
    dispatch_date DATE          NOT NULL,
    vehicle_no    NVARCHAR(20)  NULL,
    employee_id   INT           NULL,       -- who delivers (an SO, ASM or a driver's field account)
    notes         NVARCHAR(300) NULL,
    status        NVARCHAR(10)  NOT NULL CONSTRAINT DF_dispatches_status DEFAULT 'open',
    created_by    INT           NOT NULL,   -- admin_login.admin_id
    created_at    DATETIME2     NOT NULL CONSTRAINT DF_dispatches_created_at DEFAULT SYSUTCDATETIME(),
    closed_at     DATETIME2     NULL,
    CONSTRAINT FK_dispatches_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_dispatches_employee FOREIGN KEY (employee_id) REFERENCES dbo.employee_login (emp_id),
    CONSTRAINT CK_dispatches_status CHECK (status IN ('open', 'closed'))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_dispatches_company_date')
    CREATE INDEX IX_dispatches_company_date ON order_book.dispatches (company_id, dispatch_date DESC);
GO
IF OBJECT_ID('order_book.dispatch_invoices') IS NULL
CREATE TABLE order_book.dispatch_invoices (
    dispatch_id       INT           NOT NULL,
    invoice_id        INT           NOT NULL,
    seq               INT           NOT NULL,   -- drop order
    delivery_status   NVARCHAR(10)  NULL,       -- null = not yet; delivered | partial | refused
    delivered_at      DATETIME2     NULL,
    delivered_by_kind NVARCHAR(10)  NULL,
    delivered_by_id   INT           NULL,
    note              NVARCHAR(200) NULL,
    pod_url           NVARCHAR(500) NULL,       -- proof-of-delivery photo (lib/uploads.js)
    latitude          DECIMAL(10,6) NULL,
    longitude         DECIMAL(10,6) NULL,
    cn_id             INT           NULL,       -- the credit note for what came back
    CONSTRAINT PK_dispatch_invoices PRIMARY KEY (dispatch_id, invoice_id),
    CONSTRAINT FK_dispatch_invoices_dispatch FOREIGN KEY (dispatch_id) REFERENCES order_book.dispatches (dispatch_id) ON DELETE CASCADE,
    CONSTRAINT FK_dispatch_invoices_invoice FOREIGN KEY (invoice_id) REFERENCES order_book.invoices (invoice_id),
    CONSTRAINT FK_dispatch_invoices_cn FOREIGN KEY (cn_id) REFERENCES order_book.credit_notes (cn_id),
    CONSTRAINT CK_dispatch_invoices_status CHECK (delivery_status IN ('delivered', 'partial', 'refused'))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_dispatch_invoices_invoice')
    CREATE INDEX IX_dispatch_invoices_invoice ON order_book.dispatch_invoices (invoice_id);
GO
