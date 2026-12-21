-- 013_employee_tracking: background location pings while an employee is
-- punched in. Used by: src/services/tracking.js (POST /api/attendance/track
-- writes, GET /api/attendance/live reads the latest per employee) and
-- src/services/attendance.js (pings join the check-out route distance).
-- Separate from employee_location, which holds shop visits: the visit views
-- would otherwise fill up with shop-less points.
-- recorded_at is India wall time like the other business timestamps
-- (src/lib/dates.js). Rows older than 90 days are purged by src/jobs.js.
IF OBJECT_ID('dbo.employee_tracking') IS NULL
CREATE TABLE dbo.employee_tracking (
    id          BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_employee_tracking PRIMARY KEY,
    emp_id      INT           NOT NULL,
    company_id  NVARCHAR(30)  NOT NULL,
    in_out_id   INT           NOT NULL,   -- the check-in this ping belongs to
    latitude    DECIMAL(10,7) NOT NULL,
    longitude   DECIMAL(10,7) NOT NULL,
    accuracy_m  DECIMAL(8,2)  NULL,
    recorded_at DATETIME2     NOT NULL,
    created_at  DATETIME2     NOT NULL CONSTRAINT DF_employee_tracking_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT CK_employee_tracking_lat CHECK (latitude BETWEEN -90 AND 90),
    CONSTRAINT CK_employee_tracking_lng CHECK (longitude BETWEEN -180 AND 180),
    -- History must survive deactivating an employee (they are never deleted).
    CONSTRAINT FK_employee_tracking_employee FOREIGN KEY (emp_id)
        REFERENCES dbo.employee_login (emp_id) ON DELETE NO ACTION,
    -- Tracking data belongs to the check-in; ending one never deletes it.
    CONSTRAINT FK_employee_tracking_checkin FOREIGN KEY (in_out_id)
        REFERENCES dbo.employee_checkin (in_out_id) ON DELETE NO ACTION
);
GO
-- Latest point per employee (live map) and points of one check-in (route).
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_employee_tracking_emp_recorded')
    CREATE INDEX IX_employee_tracking_emp_recorded ON dbo.employee_tracking (emp_id, recorded_at);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_employee_tracking_in_out_id')
    CREATE INDEX IX_employee_tracking_in_out_id ON dbo.employee_tracking (in_out_id);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_employee_tracking_company_id')
    CREATE INDEX IX_employee_tracking_company_id ON dbo.employee_tracking (company_id);
GO
