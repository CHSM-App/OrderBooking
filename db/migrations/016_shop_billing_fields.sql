-- 016_shop_billing_fields: what an invoice and the shop's ledger need about a
-- shop (FEATURE_PLAN.md Phase 0). Used by: src/services/shops.js (create, and
-- PUT /api/shops/:id). state_code comes from the GSTIN when there is one; it
-- decides CGST+SGST vs IGST in Phase 2. price_list_id gets its foreign key in
-- 018_price_lists. The balance itself is never stored (Phase 4): only the
-- opening balance carried over from before the app.
ALTER TABLE dbo.shop_details ALTER COLUMN address NVARCHAR(250) NULL;
GO
IF COL_LENGTH('dbo.shop_details', 'gstin') IS NULL
    ALTER TABLE dbo.shop_details ADD
        gstin                NVARCHAR(15)  NULL,
        state_code           CHAR(2)       NULL,
        pincode              NVARCHAR(6)   NULL,
        price_list_id        INT           NULL,
        credit_limit         DECIMAL(12,2) NULL,   -- NULL = no limit
        opening_balance      DECIMAL(12,2) NOT NULL CONSTRAINT DF_shop_details_opening_balance DEFAULT 0,
        opening_balance_date DATE          NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_shop_details_credit_limit')
    ALTER TABLE dbo.shop_details WITH CHECK ADD CONSTRAINT CK_shop_details_credit_limit
        CHECK (credit_limit IS NULL OR credit_limit >= 0);
GO
