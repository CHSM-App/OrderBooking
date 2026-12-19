-- Rollback 011_admin_email_nullable_unique: restores the original constraint.
-- SQL Server's UNIQUE constraint allows only one NULL, so this cannot run
-- while two admins have no email; say so instead of failing mid-way.
IF (SELECT COUNT(*) FROM dbo.admin_login WHERE email IS NULL) > 1
    THROW 50011, 'Cannot restore UQ_admin_login_email: more than one admin has no email. Give them emails (or delete test data) first.', 1;
GO
DROP INDEX IF EXISTS UQ_admin_login_email ON dbo.admin_login;
GO
ALTER TABLE dbo.admin_login ADD CONSTRAINT UQ_admin_login_email UNIQUE (email);
GO
