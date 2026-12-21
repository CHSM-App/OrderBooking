-- 014_admin_field_account: admins can do SO/ASM field work (orders, shop
-- check-ins, attendance) under their own name. Orders, visits and check-ins
-- reference dbo.employee_login, so each admin gets a linked employee row,
-- created on first field use by src/middleware/auth.js (requireField).
-- That row has role_id 1 (no outlet-type restriction) and no mobile, so it
-- can never sign in by OTP: it is only reachable through the admin's token.
IF COL_LENGTH('dbo.admin_login', 'field_emp_id') IS NULL
    ALTER TABLE dbo.admin_login ADD field_emp_id INT NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_admin_login_field_emp')
    ALTER TABLE dbo.admin_login WITH CHECK ADD CONSTRAINT FK_admin_login_field_emp
        FOREIGN KEY (field_emp_id) REFERENCES dbo.employee_login (emp_id) ON DELETE NO ACTION;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_admin_login_field_emp_id')
    CREATE UNIQUE INDEX UQ_admin_login_field_emp_id ON dbo.admin_login (field_emp_id) WHERE field_emp_id IS NOT NULL;
GO
