-- 010_indexes: tenant-first and foreign-key indexes.
-- Why: only primary keys were indexed, so every tenant query scanned. The
-- composite indexes match real queries in src/services (tenant or employee
-- first, then date).
-- tenant / FK
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_employee_login_company_id')
    CREATE INDEX IX_employee_login_company_id ON dbo.employee_login (company_id);
GO
-- login lookup by mobile
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_employee_login_emp_mobile')
    CREATE INDEX IX_employee_login_emp_mobile ON dbo.employee_login (emp_mobile);
GO
-- FK
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_employee_login_region_id')
    CREATE INDEX IX_employee_login_region_id ON dbo.employee_login (region_id);
GO
-- tenant / FK
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_admin_login_company_id')
    CREATE INDEX IX_admin_login_company_id ON dbo.admin_login (company_id);
GO
-- tenant / FK
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_region_company_id')
    CREATE INDEX IX_region_company_id ON dbo.region (company_id);
GO
-- tenant; employee shop list filters by region
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_shop_details_company_region')
    CREATE INDEX IX_shop_details_company_region ON dbo.shop_details (company_id, region_id);
GO
-- FK
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_shop_details_region_id')
    CREATE INDEX IX_shop_details_region_id ON dbo.shop_details (region_id);
GO
-- tenant / FK
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_products_company_id')
    CREATE INDEX IX_products_company_id ON dbo.products (company_id);
GO
-- FK
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_product_subitems_product_id')
    CREATE INDEX IX_product_subitems_product_id ON dbo.product_subitems (product_id);
GO
-- tenant date-range reports (pitfall 12)
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_orders_company_order_date')
    CREATE INDEX IX_orders_company_order_date ON order_book.orders (company_id, order_date);
GO
-- employee order list / visit join
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_orders_employee_order_date')
    CREATE INDEX IX_orders_employee_order_date ON order_book.orders (employee_id, order_date);
GO
-- FK
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_orders_shop_id')
    CREATE INDEX IX_orders_shop_id ON order_book.orders (shop_id);
GO
-- FK
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_order_items_order_id')
    CREATE INDEX IX_order_items_order_id ON order_book.order_items (order_id);
GO
-- FK
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_order_items_product_id')
    CREATE INDEX IX_order_items_product_id ON order_book.order_items (product_id);
GO
-- FK
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_order_items_sub_item_id')
    CREATE INDEX IX_order_items_sub_item_id ON order_book.order_items (sub_item_id);
GO
-- route/visit queries by employee and time
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_employee_location_emp_punchin')
    CREATE INDEX IX_employee_location_emp_punchin ON dbo.employee_location (emp_id, punchIn);
GO
-- FK
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_employee_location_shop_id')
    CREATE INDEX IX_employee_location_shop_id ON dbo.employee_location (shop_id);
GO
-- attendance by employee and date
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_employee_checkin_emp_checkin')
    CREATE INDEX IX_employee_checkin_emp_checkin ON dbo.employee_checkin (emp_id, checkIn);
GO
-- tenant / latest payment
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_payments_company_date')
    CREATE INDEX IX_payments_company_date ON order_book.payments (company_id, payment_date);
GO
