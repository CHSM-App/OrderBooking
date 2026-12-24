-- 028_subscriptions: plans and their gates, account deletion requests and
-- terms acceptances (FEATURE_PLAN.md Phase 7; Billing Software mig 010, 072).
-- Used by: src/middleware/auth.js, src/services/settings.js,
-- src/routes/superadmin.js, src/routes/account.js.
-- A company past trial_ends_at without is_paid = 1, or with is_paid = 0, can
-- read and export but not write (auth.js). NULL trial = no trial limit.
IF COL_LENGTH('order_book.company', 'plan') IS NULL
    ALTER TABLE order_book.company ADD
        [plan]          NVARCHAR(20) NOT NULL CONSTRAINT DF_company_plan DEFAULT 'standard',
        max_field_staff INT          NULL,      -- null = no limit
        trial_ends_at   DATE         NULL,
        allow_van_sales BIT          NOT NULL CONSTRAINT DF_company_allow_van DEFAULT 1,
        allow_ai_scan   BIT          NOT NULL CONSTRAINT DF_company_allow_ai DEFAULT 0;
GO
-- The owner asks to delete the company's account; it is carried out after 30
-- days unless cancelled. Kept after the deletion as the record (Billing mig 010).
IF OBJECT_ID('order_book.account_deletion_requests') IS NULL
CREATE TABLE order_book.account_deletion_requests (
    request_id    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_account_deletion_requests PRIMARY KEY,
    company_id    NVARCHAR(30)  NOT NULL,
    requested_by  INT           NOT NULL,      -- admin_login.admin_id (the owner)
    phone         NVARCHAR(20)  NULL,
    reason        NVARCHAR(500) NULL,
    status        NVARCHAR(10)  NOT NULL CONSTRAINT DF_adr_status DEFAULT 'pending',
    scheduled_for DATETIME2     NOT NULL,
    completed_at  DATETIME2     NULL,
    created_at    DATETIME2     NOT NULL CONSTRAINT DF_adr_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT CK_adr_status CHECK (status IN ('pending', 'cancelled', 'completed'))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_adr_company_pending')
    CREATE UNIQUE INDEX UQ_adr_company_pending ON order_book.account_deletion_requests (company_id) WHERE status = 'pending';
GO
-- Which terms version each user accepted (Billing mig 072).
IF OBJECT_ID('order_book.terms_acceptances') IS NULL
CREATE TABLE order_book.terms_acceptances (
    acceptance_id INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_terms_acceptances PRIMARY KEY,
    company_id    NVARCHAR(30) NOT NULL,
    user_kind     NVARCHAR(10) NOT NULL,
    user_id       INT          NOT NULL,
    terms_version NVARCHAR(20) NOT NULL,
    ip_address    NVARCHAR(45) NULL,
    accepted_at   DATETIME2    NOT NULL CONSTRAINT DF_terms_acceptances_at DEFAULT SYSUTCDATETIME()
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_terms_acceptances_user_version')
    CREATE UNIQUE INDEX UQ_terms_acceptances_user_version ON order_book.terms_acceptances (user_kind, user_id, terms_version);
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
    'expense.create', 'expense.approve', 'expense.reject',
    'company.plan', 'account.delete_request', 'account.delete_cancel', 'terms.accept'));
GO
