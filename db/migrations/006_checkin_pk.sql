-- 006_checkin_pk: primary key on employee_checkin.
-- Why: the table had none, so duplicate in_out_id values were possible.
-- in_out_id stays app-assigned (MAX+1 under UPDLOCK, HOLDLOCK in
-- src/services/attendance.js) so it cannot collide with ids the legacy
-- stored procedure still assigns during the cut-over.
IF EXISTS (SELECT in_out_id FROM dbo.employee_checkin GROUP BY in_out_id HAVING COUNT(*) > 1)
    THROW 50006, 'employee_checkin has duplicate in_out_id values. De-duplicate them before adding the primary key.', 1;
GO
IF NOT EXISTS (SELECT 1 FROM sys.key_constraints WHERE name = 'PK_employee_checkin')
    ALTER TABLE dbo.employee_checkin ADD CONSTRAINT PK_employee_checkin PRIMARY KEY (in_out_id);
GO
