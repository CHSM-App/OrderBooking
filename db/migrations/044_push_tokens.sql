-- 044_push_tokens: each phone's Firebase Cloud Messaging token and who is
-- signed in on it, so an inbox notification also arrives as a push. Used by:
-- src/lib/notify.js, src/routes/notifications.js (POST notifications/token).
-- A phone that signs in as someone else re-registers: the row moves to them.
-- A dead token (app removed, signed out) is deleted when FCM says UNREGISTERED.
IF OBJECT_ID('order_book.push_tokens') IS NULL
CREATE TABLE order_book.push_tokens (
    token          VARCHAR(400)  NOT NULL CONSTRAINT PK_push_tokens PRIMARY KEY,
    company_id     NVARCHAR(30)  NOT NULL,
    recipient_kind NVARCHAR(10)  NOT NULL,   -- admin | employee
    recipient_id   INT           NOT NULL,
    updated_at     DATETIME2     NOT NULL CONSTRAINT DF_push_tokens_updated_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_push_tokens_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT CK_push_tokens_kind CHECK (recipient_kind IN ('admin', 'employee'))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_push_tokens_recipient')
    CREATE INDEX IX_push_tokens_recipient ON order_book.push_tokens (company_id, recipient_kind, recipient_id);
GO
