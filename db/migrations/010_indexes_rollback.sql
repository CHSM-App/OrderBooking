-- Rollback 010_indexes.
DROP INDEX IF EXISTS IX_employee_login_company_id ON dbo.employee_login;
GO
DROP INDEX IF EXISTS IX_employee_login_emp_mobile ON dbo.employee_login;
GO
DROP INDEX IF EXISTS IX_employee_login_region_id ON dbo.employee_login;
GO
DROP INDEX IF EXISTS IX_admin_login_company_id ON dbo.admin_login;
GO
DROP INDEX IF EXISTS IX_region_company_id ON dbo.region;
GO
DROP INDEX IF EXISTS IX_shop_details_company_region ON dbo.shop_details;
GO
DROP INDEX IF EXISTS IX_shop_details_region_id ON dbo.shop_details;
GO
DROP INDEX IF EXISTS IX_products_company_id ON dbo.products;
GO
DROP INDEX IF EXISTS IX_product_subitems_product_id ON dbo.product_subitems;
GO
DROP INDEX IF EXISTS IX_orders_company_order_date ON order_book.orders;
GO
DROP INDEX IF EXISTS IX_orders_employee_order_date ON order_book.orders;
GO
DROP INDEX IF EXISTS IX_orders_shop_id ON order_book.orders;
GO
DROP INDEX IF EXISTS IX_order_items_order_id ON order_book.order_items;
GO
DROP INDEX IF EXISTS IX_order_items_product_id ON order_book.order_items;
GO
DROP INDEX IF EXISTS IX_order_items_sub_item_id ON order_book.order_items;
GO
DROP INDEX IF EXISTS IX_employee_location_emp_punchin ON dbo.employee_location;
GO
DROP INDEX IF EXISTS IX_employee_location_shop_id ON dbo.employee_location;
GO
DROP INDEX IF EXISTS IX_employee_checkin_emp_checkin ON dbo.employee_checkin;
GO
DROP INDEX IF EXISTS IX_payments_company_date ON order_book.payments;
GO
