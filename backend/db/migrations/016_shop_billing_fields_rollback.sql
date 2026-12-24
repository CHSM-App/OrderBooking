-- Rollback 016_shop_billing_fields.
IF EXISTS (SELECT 1 FROM dbo.shop_details WHERE LEN(address) > 50)
    THROW 50016, 'Cannot narrow shop_details.address back to 50 characters: some shops have longer addresses.', 1;
GO
ALTER TABLE dbo.shop_details DROP CONSTRAINT IF EXISTS CK_shop_details_credit_limit;
ALTER TABLE dbo.shop_details DROP CONSTRAINT IF EXISTS DF_shop_details_opening_balance;
GO
IF COL_LENGTH('dbo.shop_details', 'gstin') IS NOT NULL
    ALTER TABLE dbo.shop_details DROP COLUMN
        gstin, state_code, pincode, price_list_id, credit_limit, opening_balance, opening_balance_date;
GO
ALTER TABLE dbo.shop_details ALTER COLUMN address NVARCHAR(50) NULL;
GO
