-- 027_notifications: the in-app inbox, and when each user was last seen on
-- which app version (FEATURE_PLAN.md Phase 7). Used by: src/lib/notify.js,
-- src/routes/notifications.js, src/middleware/auth.js.
-- Push (FCM) is not wired yet: the inbox is read by the app and the live feed
-- (GET /api/events) tells open admin screens to refresh.
-- recipient_kind 'admin' with recipient_id NULL = every admin of the company.
IF OBJECT_ID('order_book.notifications') IS NULL
CREATE TABLE order_book.notifications (
    notification_id INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_notifications PRIMARY KEY,
    company_id      NVARCHAR(30)  NOT NULL,
    recipient_kind  NVARCHAR(10)  NOT NULL,   -- admin | employee
    recipient_id    INT           NULL,       -- null: all admins
    type            NVARCHAR(30)  NOT NULL,   -- order.new, invoice.created, order.delivered, receipt.new, stock.low, attendance.missing
    title           NVARCHAR(100) NOT NULL,
    body            NVARCHAR(300) NULL,
    ref_type        NVARCHAR(15)  NULL,
    ref_id          INT           NULL,
    read_at         DATETIME2     NULL,       -- for an all-admins row: read by anyone
    created_at      DATETIME2     NOT NULL CONSTRAINT DF_notifications_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_notifications_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT CK_notifications_kind CHECK (recipient_kind IN ('admin', 'employee'))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_notifications_recipient')
    CREATE INDEX IX_notifications_recipient ON order_book.notifications (company_id, recipient_kind, recipient_id, notification_id DESC);
GO
-- Last seen and app version (Billing mig 030, 060); the login log is the
-- auth.login rows audit_logs already keeps.
IF COL_LENGTH('dbo.employee_login', 'last_active_at') IS NULL
    ALTER TABLE dbo.employee_login ADD last_active_at DATETIME2 NULL, app_version NVARCHAR(30) NULL;
GO
IF COL_LENGTH('dbo.admin_login', 'last_active_at') IS NULL
    ALTER TABLE dbo.admin_login ADD last_active_at DATETIME2 NULL, app_version NVARCHAR(30) NULL;
GO
