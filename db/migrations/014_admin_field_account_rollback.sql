-- Rollback 014_admin_field_account. The admins' field employee rows stay
-- (orders and visits reference them).
DROP INDEX IF EXISTS UQ_admin_login_field_emp_id ON dbo.admin_login;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_admin_login_field_emp')
    ALTER TABLE dbo.admin_login DROP CONSTRAINT FK_admin_login_field_emp;
GO
IF COL_LENGTH('dbo.admin_login', 'field_emp_id') IS NOT NULL
    ALTER TABLE dbo.admin_login DROP COLUMN field_emp_id;
GO
