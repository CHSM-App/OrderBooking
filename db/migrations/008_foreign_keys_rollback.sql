-- Rollback 008_foreign_keys.
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_employee_login_company') ALTER TABLE dbo.employee_login DROP CONSTRAINT FK_employee_login_company;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_region_company') ALTER TABLE dbo.region DROP CONSTRAINT FK_region_company;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_shop_details_company') ALTER TABLE dbo.shop_details DROP CONSTRAINT FK_shop_details_company;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_products_company') ALTER TABLE dbo.products DROP CONSTRAINT FK_products_company;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_orders_company') ALTER TABLE order_book.orders DROP CONSTRAINT FK_orders_company;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_payments_company') ALTER TABLE order_book.payments DROP CONSTRAINT FK_payments_company;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_orders_employee') ALTER TABLE order_book.orders DROP CONSTRAINT FK_orders_employee;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_orders_shop') ALTER TABLE order_book.orders DROP CONSTRAINT FK_orders_shop;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_order_items_product') ALTER TABLE order_book.order_items DROP CONSTRAINT FK_order_items_product;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_order_items_sub_item') ALTER TABLE order_book.order_items DROP CONSTRAINT FK_order_items_sub_item;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_employee_location_employee') ALTER TABLE dbo.employee_location DROP CONSTRAINT FK_employee_location_employee;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_employee_location_shop') ALTER TABLE dbo.employee_location DROP CONSTRAINT FK_employee_location_shop;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_employee_checkin_employee') ALTER TABLE dbo.employee_checkin DROP CONSTRAINT FK_employee_checkin_employee;
GO
