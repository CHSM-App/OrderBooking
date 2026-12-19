-- Rollback 011_admin_email_nullable_unique: restores the original constraint
-- (fails if two admins now have no email, which the constraint forbids).
DROP INDEX IF EXISTS UQ_admin_login_email ON dbo.admin_login;
GO
ALTER TABLE dbo.admin_login ADD CONSTRAINT UQ_admin_login_email UNIQUE (email);
GO
