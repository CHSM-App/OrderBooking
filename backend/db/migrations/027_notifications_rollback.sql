-- Rollback 027_notifications.
IF COL_LENGTH('dbo.admin_login', 'last_active_at') IS NOT NULL
    ALTER TABLE dbo.admin_login DROP COLUMN last_active_at, app_version;
GO
IF COL_LENGTH('dbo.employee_login', 'last_active_at') IS NOT NULL
    ALTER TABLE dbo.employee_login DROP COLUMN last_active_at, app_version;
GO
DROP TABLE IF EXISTS order_book.notifications;
GO
