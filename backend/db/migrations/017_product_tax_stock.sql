-- 017_product_tax_stock: tax on products and selling details on product units
-- (FEATURE_PLAN.md Phase 1). Used by: src/services/products.js (save, list),
-- src/services/orders.js (tax snapshot on each order line).
-- Tax is per product: all its units share the HSN code and GST rate.
-- price_inclusive_tax = 1: the unit price already contains the GST.
-- stock_qty / low_stock_threshold are used from Phase 5; NULL = not tracked.
IF COL_LENGTH('dbo.products', 'hsn_code') IS NULL
    ALTER TABLE dbo.products ADD
        hsn_code            NVARCHAR(8)  NULL,
        tax_rate            DECIMAL(5,2) NULL,
        price_inclusive_tax BIT NOT NULL CONSTRAINT DF_products_price_inclusive_tax DEFAULT 0;
GO
-- The GST slabs; NULL = no rate set (untaxed even with GST on).
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_products_tax_rate')
    ALTER TABLE dbo.products WITH CHECK ADD CONSTRAINT CK_products_tax_rate
        CHECK (tax_rate IS NULL OR tax_rate IN (0, 0.25, 3, 5, 12, 18, 28, 40));
GO
-- HSN/SAC: 4, 6 or 8 digits.
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_products_hsn_code')
    ALTER TABLE dbo.products WITH CHECK ADD CONSTRAINT CK_products_hsn_code
        CHECK (hsn_code IS NULL OR (LEN(hsn_code) IN (4, 6, 8) AND hsn_code NOT LIKE '%[^0-9]%'));
GO
IF COL_LENGTH('dbo.product_subitems', 'mrp') IS NULL
    ALTER TABLE dbo.product_subitems ADD
        mrp                 DECIMAL(10,2) NULL,
        barcode             NVARCHAR(50)  NULL,
        stock_qty           DECIMAL(12,3) NULL,
        low_stock_threshold DECIMAL(12,3) NULL;
GO
