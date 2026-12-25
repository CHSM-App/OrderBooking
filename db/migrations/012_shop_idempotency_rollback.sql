-- Rollback 012_shop_idempotency.
DROP INDEX IF EXISTS UQ_shop_details_company_client_shop_id ON dbo.shop_details;
GO
IF COL_LENGTH('dbo.shop_details', 'client_shop_id') IS NOT NULL
    ALTER TABLE dbo.shop_details DROP COLUMN client_shop_id;
GO
