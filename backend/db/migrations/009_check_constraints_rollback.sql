-- Rollback 009_check_constraints.
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_admin_login_active_status') ALTER TABLE dbo.admin_login DROP CONSTRAINT CK_admin_login_active_status;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_employee_login_active_status') ALTER TABLE dbo.employee_login DROP CONSTRAINT CK_employee_login_active_status;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_shop_details_active_status') ALTER TABLE dbo.shop_details DROP CONSTRAINT CK_shop_details_active_status;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_shop_details_type') ALTER TABLE dbo.shop_details DROP CONSTRAINT CK_shop_details_type;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_company_is_verified') ALTER TABLE order_book.company DROP CONSTRAINT CK_company_is_verified;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_company_active_status') ALTER TABLE order_book.company DROP CONSTRAINT CK_company_active_status;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_company_is_paid') ALTER TABLE order_book.company DROP CONSTRAINT CK_company_is_paid;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_orders_is_delivered') ALTER TABLE order_book.orders DROP CONSTRAINT CK_orders_is_delivered;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_orders_total_price') ALTER TABLE order_book.orders DROP CONSTRAINT CK_orders_total_price;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_order_items_quantity') ALTER TABLE order_book.order_items DROP CONSTRAINT CK_order_items_quantity;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_order_items_price') ALTER TABLE order_book.order_items DROP CONSTRAINT CK_order_items_price;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_product_subitems_price') ALTER TABLE dbo.product_subitems DROP CONSTRAINT CK_product_subitems_price;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_products_quantity_per_box') ALTER TABLE dbo.products DROP CONSTRAINT CK_products_quantity_per_box;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_payments_amount') ALTER TABLE order_book.payments DROP CONSTRAINT CK_payments_amount;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_employee_checkin_status') ALTER TABLE dbo.employee_checkin DROP CONSTRAINT CK_employee_checkin_status;
GO
