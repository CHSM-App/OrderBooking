-- 001_refresh_tokens: hashed, family-grouped refresh tokens.
-- Why: dbo.RefreshTokens stored raw tokens and generated ids with MAX(id)+1
-- (racy). Used by: src/services/auth.js.
-- Only the SHA-256 of a token is stored. family_id groups every rotation of one
-- login, so reuse of a revoked token can revoke the whole family.
-- The old dbo.RefreshTokens table is dropped by a later cleanup migration.
IF OBJECT_ID('dbo.refresh_tokens') IS NULL
CREATE TABLE dbo.refresh_tokens (
    id          INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_refresh_tokens PRIMARY KEY,
    user_kind   NVARCHAR(10)      NOT NULL,   -- 'admin' -> admin_login, 'employee' -> employee_login
    user_id     INT               NOT NULL,
    company_id  NVARCHAR(30)      NOT NULL,
    token_hash  CHAR(64)          NOT NULL,   -- hex SHA-256, never the raw token
    family_id   UNIQUEIDENTIFIER  NOT NULL,
    device_info NVARCHAR(500)     NULL,
    expires_at  DATETIME2         NOT NULL,   -- UTC
    revoked_at  DATETIME2         NULL,       -- UTC
    created_at  DATETIME2         NOT NULL CONSTRAINT DF_refresh_tokens_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT UQ_refresh_tokens_token_hash UNIQUE (token_hash),
    CONSTRAINT CK_refresh_tokens_user_kind CHECK (user_kind IN ('admin', 'employee')),
    -- Tokens mean nothing without their company.
    CONSTRAINT FK_refresh_tokens_company FOREIGN KEY (company_id)
        REFERENCES order_book.company (company_id) ON DELETE CASCADE
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_refresh_tokens_family_id')
    CREATE INDEX IX_refresh_tokens_family_id ON dbo.refresh_tokens (family_id);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_refresh_tokens_user')
    CREATE INDEX IX_refresh_tokens_user ON dbo.refresh_tokens (user_kind, user_id);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_refresh_tokens_company_id')
    CREATE INDEX IX_refresh_tokens_company_id ON dbo.refresh_tokens (company_id);
GO
