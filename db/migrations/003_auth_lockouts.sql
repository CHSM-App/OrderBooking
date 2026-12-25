-- 003_auth_lockouts: escalating OTP lockout per mobile number.
-- Why: the per-OTP attempt counter resets with every new OTP, so guesses were
-- only bounded by the send rate. Used by: src/services/auth.js.
-- Every 5 wrong codes locks the number for 15 min x 2^lock_count (max 24 h).
-- A correct code deletes the row.
IF OBJECT_ID('order_book.auth_lockouts') IS NULL
CREATE TABLE order_book.auth_lockouts (
    mobile_no    VARCHAR(15) NOT NULL CONSTRAINT PK_auth_lockouts PRIMARY KEY,
    failed_count INT         NOT NULL CONSTRAINT DF_auth_lockouts_failed_count DEFAULT 0,
    lock_count   INT         NOT NULL CONSTRAINT DF_auth_lockouts_lock_count DEFAULT 0,
    locked_until DATETIME2   NULL,   -- UTC
    created_at   DATETIME2   NOT NULL CONSTRAINT DF_auth_lockouts_created_at DEFAULT SYSUTCDATETIME()
);
GO
-- OTP lookups are by mobile, newest first.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_otp_verification_mobile_created')
    CREATE INDEX IX_otp_verification_mobile_created ON order_book.otp_verification (mobile_no, created_at);
GO
