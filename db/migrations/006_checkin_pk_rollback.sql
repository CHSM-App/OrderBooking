-- Rollback 006_checkin_pk.
IF EXISTS (SELECT 1 FROM sys.key_constraints WHERE name = 'PK_employee_checkin')
    ALTER TABLE dbo.employee_checkin DROP CONSTRAINT PK_employee_checkin;
GO
