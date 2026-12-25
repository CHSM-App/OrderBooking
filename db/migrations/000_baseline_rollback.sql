-- Rollback 000_baseline: drops every object the baseline created.
-- DESTROYS ALL DATA. Only meant for disposable databases (tests, local dev).
DROP PROCEDURE IF EXISTS order_book.sp_otp, order_book.sp_orders, dbo.sp_super_admin,
    dbo.sp_shop_details, dbo.sp_region, dbo.sp_product, dbo.sp_order_master,
    dbo.sp_employee_login, dbo.sp_employee_location, dbo.sp_employee_checkin,
    dbo.sp_admin_login, dbo.ManageRefreshToken;
GO
DROP VIEW IF EXISTS order_book.shops_visit_vw, order_book.orders_location_vw,
    order_book.employee_details_vw, order_book.emloyee_location_vw,
    dbo.order_details_vw, dbo.login_user_vw;
GO
-- Children before parents (FK order).
DROP TABLE IF EXISTS order_book.order_items, order_book.orders, order_book.payments,
    order_book.otp_verification, dbo.product_subitems, dbo.products,
    dbo.employee_checkin, dbo.employee_location, dbo.shop_details, dbo.employee_login,
    dbo.admin_login, dbo.RefreshTokens, dbo.region, dbo.role, order_book.company;
GO
DROP SCHEMA IF EXISTS order_book;
GO
