-- 004_audit_logs: append-only audit trail.
-- Why: who deleted a shop / changed a price / disabled a company was unknowable.
-- Used by: src/lib/audit.js (insert-only, best-effort, written after commit).
-- label snapshots a human-readable name (shop name, employee name) so entries
-- stay readable after renames/deletes. old_values/new_values are JSON objects.
-- No FKs on purpose: the log must outlive whatever it describes.
IF OBJECT_ID('dbo.audit_logs') IS NULL
CREATE TABLE dbo.audit_logs (
    id         BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_audit_logs PRIMARY KEY,
    company_id NVARCHAR(30)  NULL,       -- NULL only for platform events without a tenant
    actor_kind NVARCHAR(12)  NOT NULL,
    actor_id   INT           NULL,
    event_type NVARCHAR(40)  NOT NULL,
    entity_id  NVARCHAR(50)  NULL,
    label      NVARCHAR(200) NULL,
    old_values NVARCHAR(MAX) NULL,
    new_values NVARCHAR(MAX) NULL,
    created_at DATETIME2     NOT NULL CONSTRAINT DF_audit_logs_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT CK_audit_logs_actor_kind CHECK (actor_kind IN ('admin', 'employee', 'superadmin', 'system')),
    -- Keep in sync with EVENTS in src/lib/audit.js.
    CONSTRAINT CK_audit_logs_event_type CHECK (event_type IN (
        'auth.login', 'auth.locked', 'auth.register', 'auth.token_reuse',
        'admin.create', 'admin.update', 'admin.delete',
        'employee.create', 'employee.update', 'employee.toggle_active', 'employee.id_proof',
        'region.create', 'region.update', 'region.delete',
        'shop.create', 'shop.update', 'shop.delete',
        'product.save', 'product.subtype_delete',
        'order.create', 'order.deliver',
        'company.verify', 'company.set_paid', 'payment.record'))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_audit_logs_company_created')
    CREATE INDEX IX_audit_logs_company_created ON dbo.audit_logs (company_id, created_at);
GO
