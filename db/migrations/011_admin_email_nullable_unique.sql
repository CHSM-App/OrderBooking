-- 011_admin_email_nullable_unique: email unique only when present.
-- Why: UQ_admin_login_email was a UNIQUE constraint, which SQL Server treats
-- as allowing a single NULL. The second admin without an email (managers
-- often have none) failed with a duplicate-key error. Used by:
-- src/services/admins.js and src/services/auth.js (sign-up).
IF EXISTS (SELECT email FROM dbo.admin_login WHERE email IS NOT NULL GROUP BY email HAVING COUNT(*) > 1)
    THROW 50011, 'admin_login has duplicate non-NULL emails. De-duplicate them first.', 1;
GO
IF EXISTS (SELECT 1 FROM sys.key_constraints WHERE name = 'UQ_admin_login_email')
    ALTER TABLE dbo.admin_login DROP CONSTRAINT UQ_admin_login_email;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_admin_login_email')
    CREATE UNIQUE INDEX UQ_admin_login_email ON dbo.admin_login (email) WHERE email IS NOT NULL;
GO
