-- Rollback 017_product_tax_stock.
ALTER TABLE dbo.products DROP CONSTRAINT IF EXISTS CK_products_tax_rate;
ALTER TABLE dbo.products DROP CONSTRAINT IF EXISTS CK_products_hsn_code;
ALTER TABLE dbo.products DROP CONSTRAINT IF EXISTS DF_products_price_inclusive_tax;
GO
IF COL_LENGTH('dbo.products', 'hsn_code') IS NOT NULL
    ALTER TABLE dbo.products DROP COLUMN hsn_code, tax_rate, price_inclusive_tax;
GO
IF COL_LENGTH('dbo.product_subitems', 'mrp') IS NOT NULL
    ALTER TABLE dbo.product_subitems DROP COLUMN mrp, barcode, stock_qty, low_stock_threshold;
GO
