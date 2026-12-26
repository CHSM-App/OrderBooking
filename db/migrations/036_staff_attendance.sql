-- 036_staff_attendance: attendance for staff who do not use the app (office,
-- godown, drivers, helpers). The admin marks each day in a register; SOs and
-- ASMs keep their GPS check-in (dbo.employee_checkin). Staff are not
-- employee_login rows, so they never sign in, count toward max_field_staff
-- or appear in the sales pickers.
IF OBJECT_ID('order_book.staff') IS NULL
CREATE TABLE order_book.staff (
    staff_id    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_staff PRIMARY KEY,
    company_id  NVARCHAR(30)  NOT NULL,
    staff_name  NVARCHAR(50)  NOT NULL,
    designation NVARCHAR(50)  NULL,       -- free text: Driver, Godown, Office...
    mobile      NVARCHAR(10)  NULL,
    active      BIT           NOT NULL CONSTRAINT DF_staff_active DEFAULT 1,
    created_at  DATETIME2     NOT NULL CONSTRAINT DF_staff_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_staff_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_staff_company')
    CREATE INDEX IX_staff_company ON order_book.staff (company_id);
GO
-- One mark per person per day. No row = not marked yet.
IF OBJECT_ID('order_book.staff_attendance') IS NULL
CREATE TABLE order_book.staff_attendance (
    staff_id  INT         NOT NULL,
    att_date  DATE        NOT NULL,       -- India date
    status    VARCHAR(8)  NOT NULL,
    marked_by INT         NOT NULL,       -- the admin who marked it last
    marked_at DATETIME2   NOT NULL CONSTRAINT DF_staff_attendance_marked_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_staff_attendance PRIMARY KEY (staff_id, att_date),
    CONSTRAINT FK_staff_attendance_staff FOREIGN KEY (staff_id) REFERENCES order_book.staff (staff_id),
    CONSTRAINT FK_staff_attendance_admin FOREIGN KEY (marked_by) REFERENCES dbo.admin_login (admin_id),
    CONSTRAINT CK_staff_attendance_status CHECK (status IN ('present', 'half', 'absent', 'leave'))
);
GO
