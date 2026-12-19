-- 009_check_constraints: enumerated and range rules the code relied on.
-- Why: status/flag columns were documented only in comments (pitfall 11).
-- Flag meanings (inverted, kept for compatibility):
--   active_status: 0 = active, 1 = deactivated/deleted
--   company.is_verified: 0 = verified by superadmin, 1 = pending
--   company.is_paid / orders.is_delivered: 1 = yes
--   shop_details.type: 1 = shop, 2 = distributor/godown
-- A NULL passes a CHECK, so nullable legacy columns stay valid.
-- Pre-flight: each CHECK counts violating rows and stops with a clear message.

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_admin_login_active_status')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM dbo.admin_login WHERE NOT (active_status IN (0, 1)));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in dbo.admin_login violate active_status IN (0, 1). Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE dbo.admin_login WITH CHECK ADD CONSTRAINT CK_admin_login_active_status CHECK (active_status IN (0, 1));
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_employee_login_active_status')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM dbo.employee_login WHERE NOT (active_status IN (0, 1)));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in dbo.employee_login violate active_status IN (0, 1). Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE dbo.employee_login WITH CHECK ADD CONSTRAINT CK_employee_login_active_status CHECK (active_status IN (0, 1));
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_shop_details_active_status')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM dbo.shop_details WHERE NOT (active_status IN (0, 1)));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in dbo.shop_details violate active_status IN (0, 1). Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE dbo.shop_details WITH CHECK ADD CONSTRAINT CK_shop_details_active_status CHECK (active_status IN (0, 1));
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_shop_details_type')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM dbo.shop_details WHERE NOT (type IN (1, 2)));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in dbo.shop_details violate type IN (1, 2). Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE dbo.shop_details WITH CHECK ADD CONSTRAINT CK_shop_details_type CHECK (type IN (1, 2));
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_company_is_verified')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM order_book.company WHERE NOT (is_verified IN (0, 1)));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in order_book.company violate is_verified IN (0, 1). Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE order_book.company WITH CHECK ADD CONSTRAINT CK_company_is_verified CHECK (is_verified IN (0, 1));
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_company_active_status')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM order_book.company WHERE NOT (active_status IN (0, 1)));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in order_book.company violate active_status IN (0, 1). Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE order_book.company WITH CHECK ADD CONSTRAINT CK_company_active_status CHECK (active_status IN (0, 1));
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_company_is_paid')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM order_book.company WHERE NOT (is_paid IN (0, 1)));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in order_book.company violate is_paid IN (0, 1). Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE order_book.company WITH CHECK ADD CONSTRAINT CK_company_is_paid CHECK (is_paid IN (0, 1));
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_orders_is_delivered')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM order_book.orders WHERE NOT (is_delivered IN (0, 1)));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in order_book.orders violate is_delivered IN (0, 1). Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE order_book.orders WITH CHECK ADD CONSTRAINT CK_orders_is_delivered CHECK (is_delivered IN (0, 1));
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_orders_total_price')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM order_book.orders WHERE NOT (total_price >= 0));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in order_book.orders violate total_price >= 0. Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE order_book.orders WITH CHECK ADD CONSTRAINT CK_orders_total_price CHECK (total_price >= 0);
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_order_items_quantity')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM order_book.order_items WHERE NOT (quantity > 0));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in order_book.order_items violate quantity > 0. Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE order_book.order_items WITH CHECK ADD CONSTRAINT CK_order_items_quantity CHECK (quantity > 0);
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_order_items_price')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM order_book.order_items WHERE NOT (price >= 0 AND total_price >= 0));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in order_book.order_items violate price >= 0 AND total_price >= 0. Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE order_book.order_items WITH CHECK ADD CONSTRAINT CK_order_items_price CHECK (price >= 0 AND total_price >= 0);
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_product_subitems_price')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM dbo.product_subitems WHERE NOT (price >= 0 AND available_unit >= 0));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in dbo.product_subitems violate price >= 0 AND available_unit >= 0. Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE dbo.product_subitems WITH CHECK ADD CONSTRAINT CK_product_subitems_price CHECK (price >= 0 AND available_unit >= 0);
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_products_quantity_per_box')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM dbo.products WHERE NOT (quantity_per_box >= 0));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in dbo.products violate quantity_per_box >= 0. Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE dbo.products WITH CHECK ADD CONSTRAINT CK_products_quantity_per_box CHECK (quantity_per_box >= 0);
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_payments_amount')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM order_book.payments WHERE NOT (payment_amount > 0));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in order_book.payments violate payment_amount > 0. Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE order_book.payments WITH CHECK ADD CONSTRAINT CK_payments_amount CHECK (payment_amount > 0);
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_employee_checkin_status')
BEGIN
    DECLARE @bad INT = (SELECT COUNT(*) FROM dbo.employee_checkin WHERE NOT (checkin_status IN (0, 1)));
    IF @bad > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT(@bad, ' rows in dbo.employee_checkin violate checkin_status IN (0, 1). Fix them, then re-run.');
        THROW 50009, @msg, 1;
    END
    ALTER TABLE dbo.employee_checkin WITH CHECK ADD CONSTRAINT CK_employee_checkin_status CHECK (checkin_status IN (0, 1));
END
GO
