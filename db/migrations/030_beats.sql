-- 030_beats: route plans (FEATURE_PLAN.md Phase 9). A beat is a named round
-- of shops, in visiting order, that one SO or ASM walks on chosen weekdays.
-- Used by: src/services/beats.js, src/routes/beats.js.
-- Also adds every Phase 9 audit event (migrations 030-034), so this file
-- holds the constraint; its rollback restores Phase 8's list.
IF OBJECT_ID('order_book.beats') IS NULL
CREATE TABLE order_book.beats (
    beat_id     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_beats PRIMARY KEY,
    company_id  NVARCHAR(30) NOT NULL,
    name        NVARCHAR(60) NOT NULL,
    employee_id INT          NULL,        -- who walks it; null = not assigned yet
    weekdays    TINYINT      NOT NULL CONSTRAINT DF_beats_weekdays DEFAULT 0, -- bit 0 Monday ... bit 6 Sunday
    is_active   BIT          NOT NULL CONSTRAINT DF_beats_active DEFAULT 1,
    created_at  DATETIME2    NOT NULL CONSTRAINT DF_beats_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_beats_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_beats_employee FOREIGN KEY (employee_id) REFERENCES dbo.employee_login (emp_id),
    CONSTRAINT CK_beats_weekdays CHECK (weekdays BETWEEN 0 AND 127)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_beats_company_employee')
    CREATE INDEX IX_beats_company_employee ON order_book.beats (company_id, employee_id);
GO
IF OBJECT_ID('order_book.beat_shops') IS NULL
CREATE TABLE order_book.beat_shops (
    beat_id INT NOT NULL,
    shop_id INT NOT NULL,
    seq     INT NOT NULL,                 -- visiting order, from 1
    CONSTRAINT PK_beat_shops PRIMARY KEY (beat_id, shop_id),
    CONSTRAINT FK_beat_shops_beat FOREIGN KEY (beat_id) REFERENCES order_book.beats (beat_id) ON DELETE CASCADE,
    CONSTRAINT FK_beat_shops_shop FOREIGN KEY (shop_id) REFERENCES dbo.shop_details (shop_id)
);
GO
-- New audit events (all of Phase 9). Keep in sync with EVENTS in src/lib/audit.js.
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
    'company.plan', 'account.delete_request', 'account.delete_cancel', 'terms.accept',
    'portal.link', 'portal.login', 'portal.order', 'portal.accept', 'portal.reject',
    'quotation.create', 'quotation.convert', 'quotation.cancel',
    'beat.save', 'beat.delete', 'target.save', 'target.delete', 'scheme.save', 'scheme.delete',
    'dispatch.create', 'dispatch.deliver', 'dispatch.close', 'order.approve', 'order.reject'));
GO
