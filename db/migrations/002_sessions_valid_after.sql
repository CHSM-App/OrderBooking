-- 002_sessions_valid_after: "log out everywhere" marker per user.
-- Why: disabling a user or changing their role must take effect within a
-- minute, not when the access token expires. Used by: src/middleware/auth.js
-- (tokens issued before this time are rejected) and src/services/auth.js.
-- NULL = never reset. UTC.
IF COL_LENGTH('dbo.admin_login', 'sessions_valid_after') IS NULL
    ALTER TABLE dbo.admin_login ADD sessions_valid_after DATETIME2 NULL;
GO
IF COL_LENGTH('dbo.employee_login', 'sessions_valid_after') IS NULL
    ALTER TABLE dbo.employee_login ADD sessions_valid_after DATETIME2 NULL;
GO
