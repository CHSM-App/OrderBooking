-- Rollback 002_sessions_valid_after.
IF COL_LENGTH('dbo.admin_login', 'sessions_valid_after') IS NOT NULL
    ALTER TABLE dbo.admin_login DROP COLUMN sessions_valid_after;
GO
IF COL_LENGTH('dbo.employee_login', 'sessions_valid_after') IS NOT NULL
    ALTER TABLE dbo.employee_login DROP COLUMN sessions_valid_after;
GO
