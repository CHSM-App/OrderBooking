-- 008_foreign_keys: relationships the schema only implied.
-- Why: orphan rows (orders for a missing shop, products of a missing company)
-- were possible; the database is the last line of defence when code has a bug.
-- Pre-flight: each FK first counts orphans and stops with a clear message, so
-- the migration never fails halfway. ON DELETE choice is commented per FK.

-- dbo.employee_login.company_id -> order_book.company: ON DELETE NO ACTION (companies are never hard-deleted).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_employee_login_company')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM dbo.employee_login c
        WHERE c.company_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM order_book.company p WHERE p.company_id = c.company_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in dbo.employee_login have a company_id with no order_book.company row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE dbo.employee_login WITH CHECK ADD CONSTRAINT FK_employee_login_company
        FOREIGN KEY (company_id) REFERENCES order_book.company (company_id) ON DELETE NO ACTION;
END
GO

-- dbo.region.company_id -> order_book.company: ON DELETE NO ACTION (companies are never hard-deleted).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_region_company')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM dbo.region c
        WHERE c.company_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM order_book.company p WHERE p.company_id = c.company_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in dbo.region have a company_id with no order_book.company row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE dbo.region WITH CHECK ADD CONSTRAINT FK_region_company
        FOREIGN KEY (company_id) REFERENCES order_book.company (company_id) ON DELETE NO ACTION;
END
GO

-- dbo.shop_details.company_id -> order_book.company: ON DELETE NO ACTION (companies are never hard-deleted).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_shop_details_company')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM dbo.shop_details c
        WHERE c.company_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM order_book.company p WHERE p.company_id = c.company_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in dbo.shop_details have a company_id with no order_book.company row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE dbo.shop_details WITH CHECK ADD CONSTRAINT FK_shop_details_company
        FOREIGN KEY (company_id) REFERENCES order_book.company (company_id) ON DELETE NO ACTION;
END
GO

-- dbo.products.company_id -> order_book.company: ON DELETE NO ACTION (companies are never hard-deleted).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_products_company')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM dbo.products c
        WHERE c.company_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM order_book.company p WHERE p.company_id = c.company_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in dbo.products have a company_id with no order_book.company row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE dbo.products WITH CHECK ADD CONSTRAINT FK_products_company
        FOREIGN KEY (company_id) REFERENCES order_book.company (company_id) ON DELETE NO ACTION;
END
GO

-- order_book.orders.company_id -> order_book.company: ON DELETE NO ACTION (financial records must survive).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_orders_company')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM order_book.orders c
        WHERE c.company_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM order_book.company p WHERE p.company_id = c.company_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in order_book.orders have a company_id with no order_book.company row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE order_book.orders WITH CHECK ADD CONSTRAINT FK_orders_company
        FOREIGN KEY (company_id) REFERENCES order_book.company (company_id) ON DELETE NO ACTION;
END
GO

-- order_book.payments.company_id -> order_book.company: ON DELETE NO ACTION (financial records must survive).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_payments_company')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM order_book.payments c
        WHERE c.company_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM order_book.company p WHERE p.company_id = c.company_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in order_book.payments have a company_id with no order_book.company row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE order_book.payments WITH CHECK ADD CONSTRAINT FK_payments_company
        FOREIGN KEY (company_id) REFERENCES order_book.company (company_id) ON DELETE NO ACTION;
END
GO

-- order_book.orders.employee_id -> dbo.employee_login: ON DELETE NO ACTION (employees are deactivated (active_status), never deleted).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_orders_employee')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM order_book.orders c
        WHERE c.employee_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.employee_login p WHERE p.emp_id = c.employee_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in order_book.orders have a employee_id with no dbo.employee_login row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE order_book.orders WITH CHECK ADD CONSTRAINT FK_orders_employee
        FOREIGN KEY (employee_id) REFERENCES dbo.employee_login (emp_id) ON DELETE NO ACTION;
END
GO

-- order_book.orders.shop_id -> dbo.shop_details: ON DELETE NO ACTION (shops are deactivated (active_status), never deleted).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_orders_shop')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM order_book.orders c
        WHERE c.shop_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.shop_details p WHERE p.shop_id = c.shop_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in order_book.orders have a shop_id with no dbo.shop_details row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE order_book.orders WITH CHECK ADD CONSTRAINT FK_orders_shop
        FOREIGN KEY (shop_id) REFERENCES dbo.shop_details (shop_id) ON DELETE NO ACTION;
END
GO

-- order_book.order_items.product_id -> dbo.products: ON DELETE SET NULL (keep the line; snapshot columns from 007 keep it readable).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_order_items_product')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM order_book.order_items c
        WHERE c.product_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.products p WHERE p.product_id = c.product_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in order_book.order_items have a product_id with no dbo.products row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE order_book.order_items WITH CHECK ADD CONSTRAINT FK_order_items_product
        FOREIGN KEY (product_id) REFERENCES dbo.products (product_id) ON DELETE SET NULL;
END
GO

-- order_book.order_items.sub_item_id -> dbo.product_subitems: ON DELETE SET NULL (keep the line; snapshot columns from 007 keep it readable).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_order_items_sub_item')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM order_book.order_items c
        WHERE c.sub_item_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.product_subitems p WHERE p.sub_item_id = c.sub_item_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in order_book.order_items have a sub_item_id with no dbo.product_subitems row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE order_book.order_items WITH CHECK ADD CONSTRAINT FK_order_items_sub_item
        FOREIGN KEY (sub_item_id) REFERENCES dbo.product_subitems (sub_item_id) ON DELETE SET NULL;
END
GO

-- dbo.employee_location.emp_id -> dbo.employee_login: ON DELETE NO ACTION (visit history must survive).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_employee_location_employee')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM dbo.employee_location c
        WHERE c.emp_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.employee_login p WHERE p.emp_id = c.emp_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in dbo.employee_location have a emp_id with no dbo.employee_login row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE dbo.employee_location WITH CHECK ADD CONSTRAINT FK_employee_location_employee
        FOREIGN KEY (emp_id) REFERENCES dbo.employee_login (emp_id) ON DELETE NO ACTION;
END
GO

-- dbo.employee_location.shop_id -> dbo.shop_details: ON DELETE NO ACTION (shops are deactivated, never deleted).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_employee_location_shop')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM dbo.employee_location c
        WHERE c.shop_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.shop_details p WHERE p.shop_id = c.shop_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in dbo.employee_location have a shop_id with no dbo.shop_details row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE dbo.employee_location WITH CHECK ADD CONSTRAINT FK_employee_location_shop
        FOREIGN KEY (shop_id) REFERENCES dbo.shop_details (shop_id) ON DELETE NO ACTION;
END
GO

-- dbo.employee_checkin.emp_id -> dbo.employee_login: ON DELETE NO ACTION (attendance history must survive).
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_employee_checkin_employee')
BEGIN
    DECLARE @orphans INT = (SELECT COUNT(*) FROM dbo.employee_checkin c
        WHERE c.emp_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.employee_login p WHERE p.emp_id = c.emp_id));
    IF @orphans > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@orphans, ' rows in dbo.employee_checkin have a emp_id with no dbo.employee_login row. Fix or NULL them, then re-run.');
        THROW 50008, @msg, 1;
    END
    ALTER TABLE dbo.employee_checkin WITH CHECK ADD CONSTRAINT FK_employee_checkin_employee
        FOREIGN KEY (emp_id) REFERENCES dbo.employee_login (emp_id) ON DELETE NO ACTION;
END
GO
