-- 012_shop_idempotency: client id for offline-created shops.
-- Why: the app queues new shops offline and retries after reconnecting; a
-- retry after a lost response created the shop twice. Used by:
-- src/services/shops.js (client_shop_id = the app's shop localId).
IF COL_LENGTH('dbo.shop_details', 'client_shop_id') IS NULL
    ALTER TABLE dbo.shop_details ADD client_shop_id NVARCHAR(64) NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_shop_details_company_client_shop_id')
    CREATE UNIQUE INDEX UQ_shop_details_company_client_shop_id
        ON dbo.shop_details (company_id, client_shop_id) WHERE client_shop_id IS NOT NULL;
GO
