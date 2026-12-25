-- Rollback 003_auth_lockouts.
DROP INDEX IF EXISTS IX_otp_verification_mobile_created ON order_book.otp_verification;
GO
DROP TABLE IF EXISTS order_book.auth_lockouts;
GO
