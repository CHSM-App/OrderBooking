-- 026_expense_claims: field staff's expense and travel-allowance claims
-- (FEATURE_PLAN.md Phase 6; the shape of Billing Software's routes/expenses.js).
-- Used by: src/services/expenses.js.
-- A travel claim's amount is the day's check-in distance (employee_checkin.
-- total_distance_km) times company.ta_rate_per_km, worked out by the server;
-- other claims are what the employee typed, with an optional bill photo.
IF OBJECT_ID('order_book.expense_claims') IS NULL
CREATE TABLE order_book.expense_claims (
    claim_id      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_expense_claims PRIMARY KEY,
    company_id    NVARCHAR(30)  NOT NULL,
    employee_id   INT           NOT NULL,
    claim_date    DATE          NOT NULL,
    type          NVARCHAR(10)  NOT NULL,
    amount        DECIMAL(10,2) NOT NULL,
    distance_km   DECIMAL(10,2) NULL,       -- travel: the day's distance
    rate_per_km   DECIMAL(6,2)  NULL,       -- travel: the rate it was paid at
    description   NVARCHAR(200) NULL,
    bill_url      NVARCHAR(500) NULL,       -- /api/files/expense_bills/...
    status        NVARCHAR(10)  NOT NULL CONSTRAINT DF_expense_claims_status DEFAULT 'pending',
    approved_by   INT           NULL,       -- admin_login.admin_id
    decided_at    DATETIME2     NULL,
    note          NVARCHAR(200) NULL,       -- the admin's, on approval or rejection
    client_claim_id NVARCHAR(64) NULL,      -- offline idempotency
    created_at    DATETIME2     NOT NULL CONSTRAINT DF_expense_claims_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_expense_claims_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_expense_claims_employee FOREIGN KEY (employee_id) REFERENCES dbo.employee_login (emp_id),
    CONSTRAINT CK_expense_claims_type CHECK (type IN ('travel', 'food', 'stay', 'other')),
    CONSTRAINT CK_expense_claims_status CHECK (status IN ('pending', 'approved', 'rejected')),
    CONSTRAINT CK_expense_claims_amount CHECK (amount > 0)
);
GO
-- One travel claim per employee per day.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_expense_claims_travel_day')
    CREATE UNIQUE INDEX UQ_expense_claims_travel_day ON order_book.expense_claims (company_id, employee_id, claim_date)
        WHERE type = 'travel' AND status <> 'rejected';
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_expense_claims_client_id')
    CREATE UNIQUE INDEX UQ_expense_claims_client_id ON order_book.expense_claims (company_id, client_claim_id)
        WHERE client_claim_id IS NOT NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_expense_claims_company')
    CREATE INDEX IX_expense_claims_company ON order_book.expense_claims (company_id, status, claim_date);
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
    'purchase.create', 'purchase.update', 'purchase.delete',
    'expense.create', 'expense.approve', 'expense.reject'));
GO
