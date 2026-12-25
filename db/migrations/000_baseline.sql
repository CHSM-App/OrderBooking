-- 000_baseline: the schema as it existed in production on 2026-12-19,
-- exported from SSMS (formerly the hand-kept root script.sql).
--
-- Fresh databases only. On an existing database record it without running:
--   npm run migrate -- up --mark-applied 000
-- Removed from the export: CREATE DATABASE / ALTER DATABASE settings, the
-- Plesk login/user grants (host-specific) and SSMS view-designer metadata.
-- The stored procedures here are replaced by src/services/* and dropped in a
-- later migration.
IF OBJECT_ID('dbo.employee_login') IS NOT NULL
    THROW 50000, 'Baseline schema already present. Use: migrate up --mark-applied 000', 1;
GO
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO
CREATE SCHEMA [order_book]
GO
CREATE TABLE [dbo].[admin_login](
	[admin_id] [int] IDENTITY(1,1) NOT NULL,
	[admin_name] [nvarchar](50) NULL,
	[mobile_no] [nvarchar](50) NULL,
	[email] [nvarchar](50) NULL,
	[role_id] [int] NULL,
	[token] [nvarchar](max) NULL,
	[company_id] [nvarchar](30) NULL,
	[active_status] [int] NOT NULL,
	[is_superadmin] [bit] NULL,
 CONSTRAINT [PK_admin_details] PRIMARY KEY CLUSTERED 
(
	[admin_id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
 CONSTRAINT [UQ_admin_login_email] UNIQUE NONCLUSTERED 
(
	[email] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
 CONSTRAINT [UQ_admin_login_mobileNo] UNIQUE NONCLUSTERED 
(
	[mobile_no] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY] TEXTIMAGE_ON [PRIMARY]
GO
CREATE TABLE [dbo].[employee_checkin](
	[in_out_id] [int] NOT NULL,
	[emp_id] [int] NULL,
	[checkin_status] [int] NULL,
	[checkin_latitude] [decimal](10, 7) NULL,
	[checkin_longitude] [decimal](10, 7) NULL,
	[checkout_latitude] [decimal](10, 7) NULL,
	[checkout_longitude] [decimal](10, 7) NULL,
	[checkIn] [datetime] NULL,
	[checkOut] [datetime] NULL,
	[total_distance_km] [decimal](10, 6) NULL,
	[polyline] [nvarchar](max) NULL
) ON [PRIMARY] TEXTIMAGE_ON [PRIMARY]
GO
CREATE TABLE [dbo].[employee_location](
	[location_id] [int] IDENTITY(1,1) NOT NULL,
	[latitude] [decimal](10, 6) NULL,
	[longitude] [decimal](10, 6) NULL,
	[punchIn] [datetime2](7) NULL,
	[emp_id] [int] NULL,
	[accuracy] [decimal](6, 2) NULL,
	[shop_id] [int] NULL,
	[punchOut] [datetime] NULL,
PRIMARY KEY CLUSTERED 
(
	[location_id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO
CREATE TABLE [dbo].[employee_login](
	[emp_id] [int] IDENTITY(1,1) NOT NULL,
	[emp_name] [nvarchar](50) NULL,
	[emp_mobile] [nvarchar](50) NULL,
	[role_id] [int] NULL,
	[emp_address] [nvarchar](50) NULL,
	[emp_email] [nvarchar](50) NULL,
	[region_id] [int] NULL,
	[id_proof] [nvarchar](max) NULL,
	[joining_date] [date] NULL,
	[token] [nvarchar](max) NULL,
	[company_id] [nvarchar](30) NULL,
	[active_status] [int] NOT NULL,
	[deleted_date] [date] NULL,
 CONSTRAINT [PK_employee_login] PRIMARY KEY CLUSTERED 
(
	[emp_id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY] TEXTIMAGE_ON [PRIMARY]
GO
CREATE TABLE [dbo].[product_subitems](
	[sub_item_id] [int] IDENTITY(1,1) NOT NULL,
	[product_id] [int] NOT NULL,
	[available_unit] [decimal](10, 2) NOT NULL,
	[price] [decimal](10, 2) NULL,
	[created_at] [datetime] NULL,
	[measuring_unit] [nvarchar](50) NULL,
	[quantity_per_box] [int] NULL,
PRIMARY KEY CLUSTERED 
(
	[sub_item_id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO
CREATE TABLE [dbo].[products](
	[product_id] [int] IDENTITY(1,1) NOT NULL,
	[product_name] [nvarchar](100) NOT NULL,
	[product_type] [nvarchar](255) NULL,
	[created_by] [int] NULL,
	[created_at] [datetime] NULL,
	[is_active] [bit] NULL,
	[company_id] [nvarchar](30) NULL,
	[quantity_per_box] [int] NULL,
 CONSTRAINT [PK__Products__47027DF5C4893A05] PRIMARY KEY CLUSTERED 
(
	[product_id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO
CREATE TABLE [dbo].[RefreshTokens](
	[id] [int] NOT NULL,
	[user_mobile] [nvarchar](50) NOT NULL,
	[refresh_token] [nvarchar](max) NOT NULL,
	[device_info] [nvarchar](500) NULL,
	[created_at] [datetime2](7) NULL,
	[expires_at] [datetime2](7) NOT NULL,
	[revoked] [bit] NULL,
	[role_id] [int] NULL
) ON [PRIMARY] TEXTIMAGE_ON [PRIMARY]
GO
CREATE TABLE [dbo].[region](
	[region_id] [int] IDENTITY(1,1) NOT NULL,
	[region_name] [nvarchar](100) NULL,
	[pincode] [nvarchar](10) NULL,
	[district] [nvarchar](50) NULL,
	[state] [nvarchar](50) NULL,
	[created_by] [int] NULL,
	[company_id] [nvarchar](30) NULL,
 CONSTRAINT [PK__regions__01146BAEA42D6232] PRIMARY KEY CLUSTERED 
(
	[region_id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO
CREATE TABLE [dbo].[role](
	[role_id] [int] IDENTITY(1,1) NOT NULL,
	[role] [nvarchar](50) NULL,
 CONSTRAINT [PK_role] PRIMARY KEY CLUSTERED 
(
	[role_id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO
CREATE TABLE [dbo].[shop_details](
	[shop_id] [int] IDENTITY(1,1) NOT NULL,
	[shop_name] [nvarchar](50) NULL,
	[owner_name] [nvarchar](50) NULL,
	[address] [nvarchar](50) NULL,
	[mobile_no] [nvarchar](50) NULL,
	[email] [nvarchar](50) NULL,
	[region_id] [int] NULL,
	[created_by] [int] NULL,
	[latitude] [decimal](10, 6) NULL,
	[longitude] [decimal](10, 6) NULL,
	[company_id] [nvarchar](30) NULL,
	[active_status] [int] NOT NULL,
	[shop_image] [nvarchar](500) NULL,
	[type] [int] NULL,
 CONSTRAINT [PK_shop_details] PRIMARY KEY CLUSTERED 
(
	[shop_id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO
CREATE TABLE [order_book].[company](
	[company_id] [nvarchar](30) NOT NULL,
	[company_name] [nvarchar](50) NULL,
	[gstin_no] [nvarchar](20) NULL,
	[address] [nvarchar](50) NULL,
	[is_verified] [int] NOT NULL,
	[active_status] [int] NULL,
	[is_paid] [int] NULL,
 CONSTRAINT [PK_company] PRIMARY KEY CLUSTERED 
(
	[company_id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO
CREATE TABLE [order_book].[order_items](
	[order_item_id] [int] IDENTITY(1,1) NOT NULL,
	[order_id] [int] NULL,
	[product_id] [int] NULL,
	[sub_item_id] [int] NULL,
	[quantity] [int] NULL,
	[total_price] [decimal](10, 2) NULL,
	[price] [decimal](10, 2) NULL,
PRIMARY KEY CLUSTERED 
(
	[order_item_id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO
CREATE TABLE [order_book].[orders](
	[order_id] [int] IDENTITY(1,1) NOT NULL,
	[employee_id] [int] NULL,
	[shop_id] [int] NULL,
	[order_date] [datetime] NULL,
	[total_price] [decimal](10, 2) NULL,
	[created_at] [datetime] NULL,
	[company_id] [nvarchar](30) NULL,
	[is_delivered] [int] NULL,
	[delivered_on] [datetime2](7) NULL,
 CONSTRAINT [PK__orders__4659622925C0EE70] PRIMARY KEY CLUSTERED 
(
	[order_id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO
CREATE TABLE [order_book].[otp_verification](
	[id] [int] IDENTITY(1,1) NOT NULL,
	[mobile_no] [varchar](15) NULL,
	[otp_hash] [varchar](255) NULL,
	[expires_at] [datetime] NULL,
	[attempts] [int] NULL,
	[is_verified] [bit] NULL,
	[created_at] [datetime] NULL,
PRIMARY KEY CLUSTERED 
(
	[id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO
CREATE TABLE [order_book].[payments](
	[payment_id] [int] IDENTITY(1,1) NOT NULL,
	[company_id] [nvarchar](30) NULL,
	[payment_amount] [decimal](10, 2) NULL,
	[payment_date] [datetime] NULL,
 CONSTRAINT [PK_payments_1] PRIMARY KEY CLUSTERED 
(
	[payment_id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO
ALTER TABLE [dbo].[admin_login] ADD  DEFAULT ((0)) FOR [active_status]
GO
ALTER TABLE [dbo].[employee_checkin] ADD  DEFAULT ((0)) FOR [total_distance_km]
GO
ALTER TABLE [dbo].[employee_login] ADD  DEFAULT ((0)) FOR [active_status]
GO
ALTER TABLE [dbo].[product_subitems] ADD  DEFAULT (getdate()) FOR [created_at]
GO
ALTER TABLE [dbo].[products] ADD  CONSTRAINT [DF__Products__create__4959E263]  DEFAULT (getdate()) FOR [created_at]
GO
ALTER TABLE [dbo].[products] ADD  CONSTRAINT [DF__products__is_act__7908F585]  DEFAULT ((1)) FOR [is_active]
GO
ALTER TABLE [dbo].[products] ADD  DEFAULT ((0)) FOR [quantity_per_box]
GO
ALTER TABLE [dbo].[shop_details] ADD  DEFAULT ((0)) FOR [active_status]
GO
ALTER TABLE [order_book].[orders] ADD  CONSTRAINT [DF__orders__order_da__14B10FFA]  DEFAULT (getdate()) FOR [order_date]
GO
ALTER TABLE [order_book].[orders] ADD  CONSTRAINT [DF__orders__created___15A53433]  DEFAULT (getdate()) FOR [created_at]
GO
ALTER TABLE [order_book].[otp_verification] ADD  DEFAULT ((0)) FOR [attempts]
GO
ALTER TABLE [order_book].[otp_verification] ADD  DEFAULT ((0)) FOR [is_verified]
GO
ALTER TABLE [order_book].[otp_verification] ADD  DEFAULT (getdate()) FOR [created_at]
GO
ALTER TABLE [dbo].[admin_login]  WITH CHECK ADD  CONSTRAINT [FK_admin_login_company] FOREIGN KEY([company_id])
REFERENCES [order_book].[company] ([company_id])
GO
ALTER TABLE [dbo].[admin_login] CHECK CONSTRAINT [FK_admin_login_company]
GO
ALTER TABLE [dbo].[admin_login]  WITH CHECK ADD  CONSTRAINT [FK_admin_role] FOREIGN KEY([role_id])
REFERENCES [dbo].[role] ([role_id])
GO
ALTER TABLE [dbo].[admin_login] CHECK CONSTRAINT [FK_admin_role]
GO
ALTER TABLE [dbo].[admin_login]  WITH CHECK ADD  CONSTRAINT [FK_role_adminlogin] FOREIGN KEY([role_id])
REFERENCES [dbo].[role] ([role_id])
GO
ALTER TABLE [dbo].[admin_login] CHECK CONSTRAINT [FK_role_adminlogin]
GO
ALTER TABLE [dbo].[employee_login]  WITH CHECK ADD  CONSTRAINT [FK_region_employeelogin] FOREIGN KEY([region_id])
REFERENCES [dbo].[region] ([region_id])
ON UPDATE CASCADE
GO
ALTER TABLE [dbo].[employee_login] CHECK CONSTRAINT [FK_region_employeelogin]
GO
ALTER TABLE [dbo].[employee_login]  WITH CHECK ADD  CONSTRAINT [FK_role_employeelogin] FOREIGN KEY([role_id])
REFERENCES [dbo].[role] ([role_id])
GO
ALTER TABLE [dbo].[employee_login] CHECK CONSTRAINT [FK_role_employeelogin]
GO
ALTER TABLE [dbo].[product_subitems]  WITH CHECK ADD  CONSTRAINT [FK_product_items_Products] FOREIGN KEY([product_id])
REFERENCES [dbo].[products] ([product_id])
GO
ALTER TABLE [dbo].[product_subitems] CHECK CONSTRAINT [FK_product_items_Products]
GO
ALTER TABLE [dbo].[shop_details]  WITH CHECK ADD  CONSTRAINT [FK_region__shopdetails] FOREIGN KEY([region_id])
REFERENCES [dbo].[region] ([region_id])
GO
ALTER TABLE [dbo].[shop_details] CHECK CONSTRAINT [FK_region__shopdetails]
GO
ALTER TABLE [order_book].[order_items]  WITH CHECK ADD  CONSTRAINT [FK_order_items_orders] FOREIGN KEY([order_id])
REFERENCES [order_book].[orders] ([order_id])
GO
ALTER TABLE [order_book].[order_items] CHECK CONSTRAINT [FK_order_items_orders]
GO
CREATE VIEW [dbo].[login_user_vw]
AS
WITH LatestCheckin AS (
    SELECT emp_id, checkin_status,
           ROW_NUMBER() OVER (PARTITION BY emp_id ORDER BY checkin DESC) AS rn
    FROM dbo.employee_checkin
),
LatestPayment AS (
    SELECT company_id, payment_date,
           ROW_NUMBER() OVER (PARTITION BY company_id ORDER BY payment_date DESC) AS rn
    FROM order_book.payments
)

/* Employee डेटा */
SELECT 
    e.emp_name AS name,
    r.role,
    c.company_id,
    c.gstin_no,
    c.company_name,
    c.is_verified,
    c.is_paid,
    lp.payment_date,  -- ✅ added here
    e.emp_mobile AS mobile_no,
    e.emp_id AS user_id,
    e.role_id,
    e.emp_email,
    e.region_id,
    e.active_status,
    e.joining_date,
    e.emp_address AS address,
    lc.checkin_status,
    NULL AS token,
    NULL AS is_superadmin

FROM order_book.company c
INNER JOIN dbo.employee_login e ON c.company_id = e.company_id
INNER JOIN dbo.role r ON e.role_id = r.role_id
LEFT JOIN LatestCheckin lc ON e.emp_id = lc.emp_id AND lc.rn = 1
LEFT JOIN LatestPayment lp ON c.company_id = lp.company_id AND lp.rn = 1

UNION ALL

/* Admin डेटा */
SELECT 
    a.admin_name AS name,
    r.role,
    c.company_id,
    c.gstin_no,
    c.company_name,
    c.is_verified,
    c.is_paid,
    lp.payment_date,  -- ✅ added here also
    a.mobile_no,
    a.admin_id AS user_id,
    r.role_id,
    a.email,
    0 AS region_id,
    a.active_status,
    NULL AS joining_date,
    NULL AS address,
    NULL AS checkin_status,
    NULL AS token,
    a.is_superadmin

FROM order_book.company c
INNER JOIN dbo.admin_login a ON c.company_id = a.company_id
INNER JOIN dbo.role r ON a.role_id = r.role_id
LEFT JOIN LatestPayment lp ON c.company_id = lp.company_id AND lp.rn = 1;
GO
CREATE VIEW [dbo].[order_details_vw]
AS
SELECT TOP (100) PERCENT order_book.orders.order_id, order_book.orders.order_date, order_book.orders.shop_id, dbo.shop_details.shop_name, order_book.orders.total_price AS order_total_price, order_book.order_items.order_item_id, 
                  order_book.order_items.product_id, dbo.products.product_name, dbo.products.product_type, order_book.order_items.sub_item_id, order_book.order_items.quantity, order_book.order_items.total_price AS item_total_price, 
                  order_book.orders.company_id, dbo.employee_login.emp_name, dbo.shop_details.address, order_book.orders.employee_id, dbo.shop_details.owner_name, dbo.shop_details.mobile_no, dbo.shop_details.email, dbo.shop_details.region_id, 
                  dbo.region.region_name, order_book.order_items.price AS product_price, order_book.orders.is_delivered, dbo.shop_details.type, dbo.products.quantity_per_box, order_book.orders.delivered_on
FROM     order_book.orders INNER JOIN
                  dbo.shop_details ON order_book.orders.shop_id = dbo.shop_details.shop_id INNER JOIN
                  order_book.order_items ON order_book.orders.order_id = order_book.order_items.order_id INNER JOIN
                  dbo.products ON order_book.order_items.product_id = dbo.products.product_id INNER JOIN
                  dbo.employee_login ON order_book.orders.employee_id = dbo.employee_login.emp_id INNER JOIN
                  dbo.region ON dbo.shop_details.region_id = dbo.region.region_id
GO
CREATE VIEW [order_book].[emloyee_location_vw]
AS
SELECT dbo.shop_details.address, dbo.shop_details.shop_name, dbo.shop_details.owner_name, dbo.shop_details.mobile_no, dbo.employee_location.latitude, dbo.employee_location.location_id, dbo.employee_location.longitude, 
                  dbo.employee_location.punchIn, dbo.employee_location.emp_id, dbo.employee_location.accuracy, dbo.employee_location.punchOut, dbo.shop_details.shop_id
FROM     dbo.employee_location INNER JOIN
                  dbo.shop_details ON dbo.employee_location.shop_id = dbo.shop_details.shop_id
GO
CREATE VIEW [order_book].[employee_details_vw]
AS
WITH LatestCheckin AS (
    SELECT 
        ec.emp_id, 
        ec.checkin_status, 
        ROW_NUMBER() OVER (
            PARTITION BY ec.emp_id 
            ORDER BY ec.checkIn DESC
        ) AS rn
    FROM dbo.employee_checkin ec
)

SELECT  
    e.emp_id, 
    e.emp_name, 
    e.emp_mobile, 
    e.role_id, 
    e.emp_address, 
    e.emp_email, 
    e.region_id, 
    r.region_name, 
    e.id_proof, 
    e.joining_date, 
    e.token, 
    e.company_id, 
    c.company_name, 
    ISNULL(lc.checkin_status, 0) AS checkin_status, 
    e.active_status
FROM dbo.employee_login e
LEFT JOIN LatestCheckin lc 
    ON e.emp_id = lc.emp_id AND lc.rn = 1
LEFT JOIN dbo.region r 
    ON e.region_id = r.region_id
LEFT JOIN order_book.company c 
    ON e.company_id = c.company_id;
GO
CREATE VIEW [order_book].[orders_location_vw]
AS
SELECT TOP (100) PERCENT dbo.employee_location.punchOut, dbo.employee_location.location_id, dbo.employee_location.latitude, dbo.employee_location.longitude, dbo.employee_location.punchIn, dbo.order_details_vw.order_id, 
                  dbo.order_details_vw.order_date, dbo.order_details_vw.order_total_price, dbo.order_details_vw.order_item_id, dbo.order_details_vw.product_id, dbo.order_details_vw.product_name, dbo.order_details_vw.product_type, 
                  dbo.order_details_vw.sub_item_id, dbo.order_details_vw.quantity, dbo.order_details_vw.item_total_price, dbo.order_details_vw.product_price, dbo.order_details_vw.company_id, dbo.order_details_vw.emp_name, 
                  dbo.order_details_vw.address, dbo.order_details_vw.owner_name, dbo.order_details_vw.mobile_no, dbo.order_details_vw.email, dbo.employee_location.emp_id AS employee_id, dbo.employee_location.shop_id, 
                  dbo.shop_details.shop_name, dbo.region.region_name, dbo.shop_details.region_id, order_book.company.company_name, dbo.order_details_vw.type, dbo.order_details_vw.quantity_per_box, dbo.order_details_vw.is_delivered
FROM     dbo.employee_location LEFT OUTER JOIN
                  dbo.order_details_vw INNER JOIN
                  order_book.company ON dbo.order_details_vw.company_id = order_book.company.company_id ON dbo.employee_location.punchOut = dbo.order_details_vw.order_date LEFT OUTER JOIN
                  dbo.region INNER JOIN
                  dbo.shop_details ON dbo.region.region_id = dbo.shop_details.region_id ON dbo.employee_location.shop_id = dbo.shop_details.shop_id
ORDER BY dbo.employee_location.location_id
GO
CREATE VIEW [order_book].[shops_visit_vw]
AS
SELECT dbo.employee_location.punchIn, dbo.employee_location.punchOut, dbo.employee_location.emp_id, dbo.shop_details.shop_name, dbo.shop_details.owner_name, dbo.shop_details.address, dbo.shop_details.mobile_no, 
                  dbo.shop_details.email, dbo.region.region_name, dbo.employee_location.location_id, dbo.employee_location.latitude, dbo.employee_location.longitude
FROM     dbo.shop_details RIGHT OUTER JOIN
                  dbo.employee_location ON dbo.shop_details.shop_id = dbo.employee_location.shop_id LEFT OUTER JOIN
                  dbo.region ON dbo.shop_details.region_id = dbo.region.region_id
GO
CREATE   PROCEDURE [dbo].[ManageRefreshToken]
    @operation       NVARCHAR(20),       -- 'insert', 'get', or 'revoke'
    
    -- Insert fields
    @user_mobile     NVARCHAR(50) = NULL,
    @refresh_token   NVARCHAR(MAX) = NULL,
    @device_info     NVARCHAR(500) = NULL,
    @ip_address      NVARCHAR(100) = NULL,
    @expires_at      DATETIME2 = NULL
AS
BEGIN
    SET NOCOUNT ON;


	IF @operation = 'insert'
BEGIN
    DECLARE @new INT;
    DECLARE @role_id INT;

    -- Get new ID
    SELECT TOP (1) @new = id
    FROM dbo.RefreshTokens
    ORDER BY id DESC;

    IF @new IS NULL OR @new = 0
        SET @new = 1;
    ELSE
        SET @new = @new + 1;

    -- Get role_id from view
    SELECT @role_id = role_id
    FROM login_user_vw
    WHERE mobile_no = @user_mobile;

    -- Insert including role_id
    INSERT INTO dbo.RefreshTokens
    (
        id,
        user_mobile,
        refresh_token,
        device_info,
        expires_at,
        role_id,
		revoked
    )
    VALUES
    (
        @new,
        @user_mobile,
        @refresh_token,
        @device_info,
        @expires_at,
        @role_id,
		0
    );

    -- return role_id to API
    SELECT @role_id AS role_id;

    RETURN;
END

    -- Get Operation ------------------------------------------------
    IF @operation = 'get'
    BEGIN
        SELECT TOP 1 *
        FROM dbo.RefreshTokens
        WHERE refresh_token = @refresh_token
          AND revoked = 0
          AND expires_at >   SYSUTCDATETIME();
        RETURN;
    END


    -- Revoke Operation ---------------------------------------------
    IF @operation = 'revoke'
    BEGIN
        UPDATE dbo.RefreshTokens
        SET revoked = 1
        WHERE refresh_token = @refresh_token;

        SELECT @@ROWCOUNT AS revoked_count;  -- Optional feedback
        RETURN;
    END
	IF @operation = 'AutoTask'
    BEGIN
	  DELETE FROM RefreshTokens 
      WHERE expires_at < SYSUTCDATETIME();
        DELETE FROM RefreshTokens
      WHERE id IN (
          SELECT id FROM (
              SELECT id,
                     ROW_NUMBER() OVER (
                       PARTITION BY user_mobile ORDER BY created_at DESC
                     ) AS rn
              FROM RefreshTokens
          ) t
          WHERE t.rn > 5
      )
	
    END

    -- Invalid Operation --------------------------------------------
    SELECT 'Invalid operation. Use insert, get, or revoke.' AS error_message;
END
GO
CREATE PROCEDURE [dbo].[sp_admin_login]
(
    @operation     NVARCHAR(50),
    @admin_id      INT = NULL,
    @admin_name    NVARCHAR(50) = NULL,
    @company_name  NVARCHAR(50) = NULL,
    @mobile_no     NVARCHAR(50) = NULL,
    @email         NVARCHAR(50) = NULL,
    @address       NVARCHAR(50) = NULL,
    @gstin_no      NVARCHAR(30) = NULL,
    @role_id       INT = NULL,
    @active_status INT = 0,
    @company_id    NVARCHAR(30) = NULL,
	@is_superadmin  BIT = NULL
)
AS
BEGIN
SET NOCOUNT ON;

---------------------------------------------------------
-- INSERT
---------------------------------------------------------
IF @operation = 'Insert'
BEGIN
    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @next_no INT;
        DECLARE @new_admin_id INT;

        -- Generate next company number
        SELECT @next_no =
        ISNULL(MAX(CAST(SUBSTRING(company_id,2,10) AS INT)),0) + 1
        FROM order_book.company
        WHERE company_id LIKE 'C%';

        SET @company_id =
        'C' + RIGHT('00000' + CAST(@next_no AS NVARCHAR),5);

        -------------------------------------------------
        -- Insert Company
        -------------------------------------------------
        INSERT INTO order_book.company
        (
            company_id,
            company_name,
            gstin_no,
            address,
            is_verified,
            active_status
        )
        VALUES
        (
            @company_id,
            @company_name,
            @gstin_no,
            @address,
            1,
            0
        );

        -------------------------------------------------
        -- Insert Admin
        -------------------------------------------------
        INSERT INTO admin_login
        (
            admin_name,
            mobile_no,
            email,
            role_id,
            company_id,
            active_status,
			is_superadmin
        )
        VALUES
        (
            @admin_name,
            @mobile_no,
            @email,
            @role_id,
            @company_id,
            0,
			1
        );

        SET @new_admin_id = SCOPE_IDENTITY();

        COMMIT TRANSACTION;

        SELECT 
        @new_admin_id AS admin_id,
        @company_id AS company_id;

    END TRY
    BEGIN CATCH

        ROLLBACK TRANSACTION;

        SELECT
        ERROR_MESSAGE() AS ErrorMessage,
        ERROR_LINE() AS ErrorLine;

    END CATCH

RETURN;
END

---------------------------------------------------------
-- UPDATE
---------------------------------------------------------
IF @operation = 'Update'
BEGIN
    BEGIN TRY
        BEGIN TRANSACTION;

        -------------------------------------------------
        -- Update Admin
        -------------------------------------------------
        UPDATE admin_login
        SET
            admin_name = @admin_name,
            mobile_no  = @mobile_no,
            email      = @email,
            role_id    = @role_id
        WHERE admin_id = @admin_id;

        -------------------------------------------------
        -- Update Company
        -------------------------------------------------
        UPDATE order_book.company
        SET
            company_name = @company_name,
            gstin_no     = @gstin_no,
            address      = @address
        WHERE company_id =
        (
            SELECT company_id
            FROM admin_login
            WHERE admin_id = @admin_id
        );

        COMMIT TRANSACTION;

        SELECT @admin_id AS admin_id;

    END TRY
    BEGIN CATCH

        ROLLBACK TRANSACTION;

        SELECT
        ERROR_MESSAGE() AS ErrorMessage,
        ERROR_LINE() AS ErrorLine;

    END CATCH

RETURN;
END

---------------------------------------------------------
-- Add multiple admins (Manager)
---------------------------------------------------------
IF @operation = 'InsertMultipleAdmins'
BEGIN

    -- Check Mobile Number
    IF EXISTS (SELECT 1 FROM dbo.admin_login WHERE mobile_no = @mobile_no)
    BEGIN
        SELECT 
            0 AS success,
            'Mobile number already exists' AS message,
            NULL AS admin_id;
        RETURN;
    END

    -- Check Email
    IF EXISTS (SELECT 1 FROM dbo.admin_login WHERE email = @email)
    BEGIN
        SELECT 
            0 AS success,
            'Email already exists' AS message,
            NULL AS admin_id;
        RETURN;
    END

    -- Insert Admin
    INSERT INTO dbo.admin_login
    (
        admin_name,
        mobile_no,
        email,
        company_id,
        role_id,
        is_superadmin
    )
    VALUES
    (
        @admin_name,
        @mobile_no,
        @email,
        @company_id,
        @role_id,
        @is_superadmin
    );

    SET @new_admin_id = SCOPE_IDENTITY();

    SELECT
        1 AS success,
        'Admin Added Successfully' AS message,
        @new_admin_id AS admin_id;

END


---------------------------------------------------------
-- UPDATE ADMIN(Manager) DETAILS
---------------------------------------------------------
IF @operation = 'UpdateAdmin'
BEGIN
    UPDATE admin_login
    SET
        admin_name = @admin_name,
		mobile_no = @mobile_no,
        email = @email,
		company_id = @company_id,
		role_id = @role_id,
		is_superadmin = @is_superadmin
    WHERE admin_id = @admin_id;

    SELECT 1 AS success, 'Admin updated successfully' AS message, @admin_id AS admin_id;
END

---------------------------------------------------------
-- DELETE ADMIN
---------------------------------------------------------
IF @operation = 'DeleteAdmin'
BEGIN
	Update admin_login 
	set active_status = 1 where admin_id = @admin_id
END

---------------------------------------------------------
-- FETCH ADMIN DETAILS
---------------------------------------------------------
IF @operation = 'fetchAdminDetails'
BEGIN

    SELECT 
        a.admin_id,
        a.admin_name,
        a.mobile_no,
        a.email,
        a.role_id,
        a.company_id,
        c.company_name,
        c.address,
        c.gstin_no,
        a.active_status,
		a.is_superadmin
    FROM admin_login a
    LEFT JOIN order_book.company c
        ON a.company_id = c.company_id
    WHERE a.mobile_no = @mobile_no;

RETURN;
END


---------------------------------------------------------
-- FETCH ALL ADMINS
---------------------------------------------------------
IF @operation = 'fetchAdmins'
BEGIN
	select * from dbo.admin_login where company_id = @company_id AND is_superadmin = 0 and active_status = 0;
END

---------------------------------------------------------
-- CHECK PHONE
---------------------------------------------------------
IF @operation = 'check_phone'
BEGIN

    SELECT *
    FROM dbo.login_user_vw
    WHERE mobile_no = @mobile_no and 
     active_status = 0 and is_verified=0;

RETURN;
END


END
GO
CREATE PROCEDURE [dbo].[sp_employee_checkin]
  @operation VARCHAR(50),
  @in_out_id INT = null,
  @emp_id INT = null,
  @in_date DATE = NULL,
  @in_time TIME = NULL,
  @out_date DATE = NULL,
  @out_time TIME = NULL,
  @checkin_status INT = NULL,
  @company_id NVARCHAR = NULL,
  @latitude    DECIMAL(10,6) = NULL,
  @longitude   DECIMAL(10,6) = NULL,
  @total_distance_km DECIMAL(10, 6) = NULL,
  @polyline NVARCHAR(MAX) = NULL

AS
BEGIN
  SET NOCOUNT ON;

   /* ================= CHECK IN ================= */
IF @operation = 'checkIn'
BEGIN
    -- Any active check-in blocks new one
    IF EXISTS (
        SELECT 1
        FROM employee_checkin
        WHERE emp_id = @emp_id
          AND checkOut IS NULL
    )
    BEGIN
        SELECT 1 AS success, 'Already checked in' AS message;
        RETURN;
    END

    DECLARE @new INT;
    SELECT @new = ISNULL(MAX(in_out_id), 0) + 1 FROM employee_checkin;

    INSERT INTO employee_checkin (
        in_out_id,
        emp_id,
        checkin_status,
		checkin_latitude,
		checkin_longitude,
		checkIn
    )
    VALUES (
        @new,
        @emp_id,
        1,
		@latitude,
		@longitude,
		 getdate()
    );

    SELECT 1 AS success, 'Checked in successfully' AS message;
    RETURN;
END

IF @operation = 'getLocations'
	BEGIN
SELECT TOP 1
    @in_out_id = in_out_id
FROM employee_checkin
WHERE emp_id = @emp_id
ORDER BY checkIn DESC;

IF @in_out_id IS NULL
BEGIN
    SELECT 'No checkin found' AS message;
    RETURN;
END;

-- Return combined latitude & longitude
SELECT latitude, longitude
FROM
(
    -- 1️⃣ Checkin location
    SELECT 
        ec.checkin_latitude AS latitude,
        ec.checkin_longitude AS longitude,
        ec.checkIn AS sort_time
    FROM employee_checkin ec
    WHERE ec.in_out_id = @in_out_id

    UNION ALL

    -- 2️⃣ Location tracking points
    SELECT 
        el.latitude,
        el.longitude,
        el.punchIn AS sort_time
    FROM employee_location el
    INNER JOIN employee_checkin ec
        ON ec.in_out_id = @in_out_id
    WHERE el.emp_id = @emp_id
      AND el.punchIn BETWEEN ec.checkIn 
                         AND ISNULL(ec.checkOut, GETDATE())

    UNION ALL

    -- 3️⃣ Checkout location
    SELECT 
        ec.checkout_latitude,
        ec.checkout_longitude,
        ec.checkOut
    FROM employee_checkin ec
    WHERE ec.in_out_id = @in_out_id
      AND ec.checkOut IS NOT NULL
) AS combined
ORDER BY sort_time;


	END
		


IF @operation = 'checkOut'
BEGIN
    -- Get the active check-in (any date)
    SELECT TOP 1 @in_out_id = in_out_id
    FROM employee_checkin
    WHERE emp_id = @emp_id
      AND checkOut IS NULL
    ORDER BY checkIn DESC

    IF @in_out_id IS NULL
    BEGIN
        SELECT 0 AS success, 'Not checked in yet or already checked out' AS message;
        RETURN;
    END

    UPDATE employee_checkin
    SET checkOut = GETDATE(),
        checkin_status = 0, 
		checkout_latitude = @latitude,
		checkout_longitude = @longitude,
		total_distance_km = @total_distance_km,
		polyline =  @polyline
    WHERE in_out_id = @in_out_id;

    SELECT 0 AS success, 'Checked out successfully' AS message;
    RETURN;
END



IF @operation = 'fetchTodayAttendance'
  BEGIN
    SELECT TOP 1
      in_out_id,
      emp_id,   
      checkin_status,
	  checkIn,
	  checkOut
    FROM employee_checkin
    WHERE emp_id = @emp_id
    ORDER BY in_out_id DESC;
  END
 

 IF @operation = 'empAttendance'
	BEGIN
		--select * from employee_checkin where emp_id = @emp_id
  --    AND in_date >= DATEADD(YEAR, -1, GETDATE()) order by in_date;
		
		SELECT 
			ec.*,
			el.joining_date
		FROM employee_checkin ec
		LEFT JOIN employee_login el 
			ON ec.emp_id = el.emp_id
		WHERE ec.emp_id = @emp_id
		  AND ec.checkIn >= DATEADD(YEAR, -1, GETDATE())
		ORDER BY ec.checkIn;

	END


	IF @operation = 'get_employee_route'
BEGIN

    WITH ActiveCheckin AS (
        SELECT 
            emp_id,
            checkin_latitude,
            checkin_longitude,
            checkIn
        FROM employee_checkin
        WHERE checkout IS NULL
    )

    SELECT 
        emp_id,
        checkin_latitude AS latitude,
        checkin_longitude AS longitude,
        checkIn AS event_time
    FROM ActiveCheckin

    UNION ALL

    SELECT 
        l.emp_id,
        l.latitude,
        l.longitude,
        l.punchIn
    FROM employee_location l
    JOIN ActiveCheckin c 
        ON l.emp_id = c.emp_id
    WHERE l.punchIn >= c.checkIn

    ORDER BY emp_id, event_time;

END

	
	   	  
END
GO
CREATE PROCEDURE [dbo].[sp_employee_location]
(
    @operation   VARCHAR(50),

    -- Insert params
    @latitude    DECIMAL(10,6) = NULL,
    @longitude   DECIMAL(10,6) = NULL,
    @punchIn     DATETIME2  = NULL,
    @punchOut    DATETIME2  = NULL,
    @emp_id      INT           = NULL,
    @accuracy    DECIMAL(6,2)  = NULL,
    @shop_id     INT           = NULL,

    -- Get params
    @from_date   DATE          = NULL,
    @to_date     DATE          = NULL
)
AS
BEGIN
    SET NOCOUNT ON;

    /* =========================
       INSERT LOCATION (IST)
    ==========================*/
   IF @operation = 'INSERT'
BEGIN
    INSERT INTO dbo.employee_location
    (
        latitude,
        longitude,
        punchIn,
        punchOut,
        emp_id,
        accuracy,
        shop_id
    )
    VALUES
    (
        @latitude,
        @longitude,
        ISNULL(@punchIn, GETDATE()), -- IST
        @punchOut,
        @emp_id,
        @accuracy,
        @shop_id
    );

    SELECT SCOPE_IDENTITY() AS location_id;
    RETURN;
END

IF @operation = 'getEmployeeVisits'
BEGIN
    SELECT *
    FROM order_book.shops_visit_vw
    WHERE emp_id = @emp_id
      AND punchIn >= DATEADD(YEAR, -1, GETDATE());
END


    /* =========================
       GET COORDINATES
    ==========================*/
    IF @operation = 'getCoOrdinates'
    BEGIN
        --SELECT *
        --FROM dbo.employee_location
        --WHERE emp_id = @emp_id;
					SELECT 
				el.*, 
				sd.shop_name,
				sd.owner_name,
				sd.mobile_no,
				sd.address
			FROM dbo.employee_location el
			INNER JOIN dbo.shop_details sd 
				ON el.shop_id = sd.shop_id
			WHERE el.emp_id = @emp_id;
        RETURN;
    END

    /* =========================
       GET TODAY'S DATA (IST)
    ==========================*/
    IF @operation = 'GET_BY_EMP_TODAY'
    BEGIN
        SELECT *
        FROM dbo.employee_location
        WHERE emp_id = @emp_id
          AND CAST(punchIn AS DATE) = CAST(GETDATE() AS DATE)
        ORDER BY location_id DESC;
        RETURN;
    END

    /* =========================
       GET DATA BY EMP & DATE
    ==========================*/
    IF @operation = 'GET_BY_EMP_DATE'
    BEGIN
        SELECT *
        FROM dbo.employee_location
        WHERE emp_id = @emp_id
          AND CAST(punchIn AS DATE) = @from_date
        ORDER BY location_id DESC;
        RETURN;
    END

    /* =========================
       GET DATA BY EMP & DATE RANGE
    ==========================*/
    IF @operation = 'GET_BY_EMP_RANGE'
    BEGIN
        SELECT *
        FROM dbo.employee_location
        WHERE emp_id = @emp_id
          AND CAST(punchIn AS DATE) BETWEEN @from_date AND @to_date
        ORDER BY location_id DESC;
        RETURN;
    END


	IF @operation = 'getLocationDetails'
BEGIN

SET NOCOUNT ON;

SELECT

    ec.polyline,

    ec.emp_id,
	ec.total_distance_km,

    -- checkIn coordinate
    CAST(ec.checkin_latitude AS VARCHAR(50))
    + ',' +
    CAST(ec.checkin_longitude AS VARCHAR(50))
    AS checkIn,


    -- checkOut coordinate
    CAST(ec.checkout_latitude AS VARCHAR(50))
    + ',' +
    CAST(ec.checkout_longitude AS VARCHAR(50))
    AS checkout,


    ec.checkIn AS checkInDate,
	ec.checkOut as checkOutDate,



    -- shops array
ISNULL(
JSON_QUERY(
(
 SELECT
     el.shop_name,
     el.address,
     el.owner_name,
     el.mobile_no,
     el.latitude,
     el.longitude,
	 el.punchIn,
	 el.punchOut
 FROM order_book.emloyee_location_vw el
 WHERE el.emp_id = ec.emp_id
 AND el.punchIn BETWEEN ec.checkIn AND ec.checkOut
 FOR JSON PATH
)
),
'[]'
) AS shops



FROM employee_checkin ec

WHERE ec.emp_id = @emp_id and checkOut is not null

ORDER BY ec.checkIn


FOR JSON PATH
END
END;
GO
CREATE PROCEDURE [dbo].[sp_employee_login]
(
    @operation      NVARCHAR(50),
    @emp_id         INT = NULL,
    @emp_name       NVARCHAR(50) = NULL,
    @emp_mobile     NVARCHAR(50) = NULL,
    @role_id        INT = NULL,
    @emp_address    NVARCHAR(50) = NULL,
    @emp_email      NVARCHAR(50) = NULL,
    @region_id      INT = NULL,
    @image_url      NVARCHAR(MAX) = NULL,
    @id_proof       NVARCHAR(MAX) = NULL,
    @active_status  INT = 0,   -- 0 = active, 1 = inactive
    @search         NVARCHAR(200) = NULL,
    @joining_date   DATE = NULL,
	@admin_id       INT =NULL,
	@company_id     NVARCHAR(50) = NULL
)
AS
BEGIN
    SET NOCOUNT ON;

    /* ================= INSERT ================= */
    IF @operation = 'Insert'
    BEGIN
        INSERT INTO employee_login
        (
            emp_name,
            emp_mobile,
            role_id,
            emp_address,
            emp_email,
            region_id,
            id_proof,
            active_status,
            joining_date,
			company_id

        )
        VALUES
        (
            @emp_name,
            @emp_mobile,
            @role_id,
            @emp_address,
            @emp_email,
            @region_id,
            @id_proof,
            0,
            cast (GETDATE() as Date),
			@company_id
        );

        -- 🔥 RETURN AUTO GENERATED emp_id
        SELECT CAST(SCOPE_IDENTITY() AS INT) AS emp_id;
        RETURN;
    END


    /* ================= UPDATE ================= */
    IF @operation = 'Update'
    BEGIN
        UPDATE employee_login
        SET
            emp_name       =  ISNULL(@emp_name, emp_name),
            emp_mobile     = ISNULL(@emp_mobile, emp_mobile),
            role_id        = ISNULL(@role_id, role_id),
            emp_address    =ISNULL(@emp_address, emp_address),
            emp_email      = ISNULL(@emp_email, emp_email),
            region_id      = ISNULL(@region_id, region_id),
            id_proof       = ISNULL(@id_proof, id_proof),
			company_id      =  ISNULL(@company_id, company_id)
        WHERE emp_id = @emp_id;

        SELECT @emp_id AS emp_id;
        RETURN;
    END


    /* ================= FETCH ALL ================= */
    IF @operation = 'fetchEmployeeList'
    BEGIN
        SELECT *
        FROM order_book.employee_details_vw
		WHERE company_id = @company_id
   
        ORDER BY emp_id DESC;

		--SELECT 
		--	e.*,
		--	r.region_name AS region_name
		--FROM order_book.employee_details_vw e
		--LEFT JOIN region r
		--	ON e.region_id = r.region_id
		--WHERE e.company_id = @company_id;
		--	RETURN;
		END


    /* ================= FETCH BY ID ================= */
    IF @operation = 'fetchEmployeeDetails'
    BEGIN
        SELECT *
        FROM order_book.employee_details_vw
        WHERE emp_id = @emp_id;
        RETURN;

		--SELECT 
		--e.*,
  --      r.region_name AS region_name
  --  FROM employee_login e
  --  LEFT JOIN region r
  --      ON e.region_id = r.region_id
  --  WHERE e.emp_id = @emp_id;
    END

	    IF @operation = 'GetEmployeeInformation'
    BEGIN
       SELECT *
        FROM order_book.employee_details_vw
        WHERE emp_mobile = @emp_mobile;
        RETURN;
    END
    /* ================= SOFT DELETE ================= */
    IF @operation = 'Delete'
    BEGIN
        UPDATE employee_login
        SET active_status = 1,
			deleted_date = Cast(getdate() as date)
        WHERE emp_id = @emp_id;

        SELECT @emp_id AS emp_id;
        RETURN;
    END
	    /* ================= Profile Image Update  ================= */



	IF @operation ='DeleteEmployee'
	BEGIN
UPDATE employee_login
SET active_status = 
    CASE 
        WHEN active_status = 1 THEN 0
        ELSE 1
    END
WHERE emp_id = @emp_id;

SELECT @@ROWCOUNT AS affectedRows;
RETURN;

	END


	--IF @operation = 'checkMobileExists'
	--BEGIN
	--	IF EXISTS (
	--		SELECT 1
	--		FROM employee_login
	--		WHERE emp_mobile = @emp_mobile
	--		  AND company_id = @company_id
	--	)
	--		SELECT CAST(1 AS BIT) AS isExists;
	--	ELSE
	--		SELECT CAST(0 AS BIT) AS isExists;

	--	RETURN;
	--END

IF @operation = 'checkMobileExists'
BEGIN
    SELECT 
        CAST(
            CASE WHEN COUNT(*) > 0 THEN 1 ELSE 0 END 
        AS BIT) AS isExists,

        CAST(
            ISNULL(MAX(active_status), 0)
        AS BIT) AS status

    FROM login_user_vw
    WHERE mobile_no = @emp_mobile
      AND company_id = @company_id AND user_id != @emp_id AND role_id = 2;
    RETURN;
END



			   IF @operation = 'UploadIdProof'
    BEGIN
        UPDATE employee_login
        SET id_proof = @id_proof
        WHERE emp_id = @emp_id;
        RETURN;
    END



IF @operation = 'getAttendanceReport'
BEGIN
    SELECT 
        el.company_id,
        el.emp_id,
        el.emp_name,
		el.role_id,

        -- Month
        FORMAT(ec.checkIn, 'yyyy-MM') AS month,

        -- Working days
        COUNT(DISTINCT CAST(ec.checkIn AS DATE)) AS total_working_days,

        -- Total hours
        ROUND(
            SUM(
                CASE 
                    WHEN ec.checkOut IS NOT NULL 
                         AND ec.checkOut > ec.checkIn
                    THEN DATEDIFF(MILLISECOND, ec.checkIn, ec.checkOut)
                    ELSE 0
                END
            ) / 3600000.0, 2
        ) AS total_hours,

        -- ✅ Total distance
        ROUND(
            ISNULL(SUM(ec.total_distance_km), 0), 
        2) AS total_distance_km

    FROM employee_login el

    LEFT JOIN employee_checkin ec 
        ON el.emp_id = ec.emp_id

    WHERE el.company_id = @company_id

    GROUP BY 
        el.company_id,
        el.emp_id,
        el.emp_name,
		el.role_id,
        FORMAT(ec.checkIn, 'yyyy-MM')

    ORDER BY el.emp_name;
END



--	IF @operation = 'getAttendanceReport'
--BEGIN
--    SELECT 
--        el.company_id,
--        CAST(ec.checkIn AS DATE) AS in_date,
--        el.emp_id,
--        el.emp_name,

--        -- Month (yyyy-MM)
--        FORMAT(ec.checkIn, 'yyyy-MM') AS month,

--        -- Unique working days
--        COUNT(DISTINCT CAST(ec.checkIn AS DATE)) AS total_working_days,

--        -- Total hours (no negative values)
--        ROUND(
--            SUM(
--                CASE 
--                    WHEN ec.checkOut IS NOT NULL 
--                         AND ec.checkOut > ec.checkIn
--                    THEN DATEDIFF(MILLISECOND, ec.checkIn, ec.checkOut)
--                    ELSE 0
--                END
--            ) / 3600000.0, 2
--        ) AS total_hours

--    FROM employee_login el
--    INNER JOIN employee_checkin ec 
--        ON el.emp_id = ec.emp_id

--    WHERE el.company_id = @company_id

--    GROUP BY 
--        el.company_id,
--        CAST(ec.checkIn AS DATE),
--        el.emp_id,
--        el.emp_name,
--        FORMAT(ec.checkIn, 'yyyy-MM')

--    ORDER BY el.emp_name;
--END



	


END;
GO
CREATE PROCEDURE [dbo].[sp_order_master]
(
   @operation NVARCHAR(50) = NULL,
   @order_id INT = 0,
   @shop_id INT = NULL,
   @employee_id INT = NULL,
   @order_date DATETIME = NULL,
   @total_amount DECIMAL(18, 0) = NULL,
   @status NVARCHAR(50) = NULL
)
AS
BEGIN

    /*================= INSERT / UPDATE =================*/
    IF @operation = 'Update'
    BEGIN
        IF @order_id = 0
        BEGIN
            INSERT INTO order_master
            (
               shop_id,
			   employee_id,
			   order_date,
			   total_amount,
			   status
            )
            VALUES
            (
                @shop_id,
                @employee_id,
                @order_date,
                @total_amount,
                @status             
            );

            -- Return newly inserted order_id
            SELECT SCOPE_IDENTITY() AS order_id;
        END
        ELSE
        BEGIN
            UPDATE order_master
            SET
				shop_id = @shop_id,
                employee_id = employee_id,
                order_date = @order_date,
                total_amount = @total_amount,
                status = @status
            WHERE order_id = @order_id;

            -- Return updated order_id
            SELECT @order_id AS order_id;
        END
    END

    /* ================= SELECT BY ID ================= */
    IF @operation = 'fetchOrderList'
    BEGIN
        SELECT *
        FROM order_master
		WHERE order_id = @order_id     
    END

    /* ================= DELETE (SOFT DELETE) ================= */
    IF @operation = 'Delete'
    BEGIN
		DELETE FROM order_master
        WHERE order_id = @order_id;
    END
END;
GO
CREATE PROCEDURE [dbo].[sp_product]
(
    @operation        NVARCHAR(50),

    -- Product Master
    @product_id       INT = NULL,
    @product_name     NVARCHAR(100) = NULL,
    @product_type     NVARCHAR(50) = NULL,
    @created_by       INT = NULL,
	  @company_id          NVARCHAR(50) = NULL,
    -- JSON for multiple subitems
    @subtypes_json    NVARCHAR(MAX) = NULL,
	@sub_item_id   INT = NULL,
	@quantity_per_box INT = 0
)
AS
BEGIN
    SET NOCOUNT ON;

    /* ================= INSERT PRODUCT + SUBTYPES ================= */
 IF @operation = 'InsertWithSubTypes'
BEGIN
    DECLARE @existing_product_id INT;

    -- Check if product exists ONLY by product_id
    SELECT @existing_product_id = product_id
    FROM dbo.products
    WHERE product_id = @product_id;

    ------------------------------------------------------------
    -- 1️⃣ UPDATE if product exists
    ------------------------------------------------------------
    IF @existing_product_id IS NOT NULL
    BEGIN
        UPDATE dbo.products
        SET 
            product_name = @product_name,
			quantity_per_box = @quantity_per_box,
            created_by   = @created_by,
            company_id   = @company_id
        WHERE product_id = @product_id;

        SET @existing_product_id = @product_id;
    END
    ------------------------------------------------------------
    -- 2️⃣ INSERT if product does not exist
    ------------------------------------------------------------
    ELSE
    BEGIN
        INSERT INTO dbo.products
        (
            product_name,
            created_by,
            created_at,
            company_id,
			quantity_per_box
        )
        VALUES
        (
            @product_name,
            @created_by,
            GETDATE(),
            @company_id,
			@quantity_per_box
        );

        SET @existing_product_id = SCOPE_IDENTITY();
    END


    ------------------------------------------------------------
    -- 3️⃣ Insert subitems (skip exact duplicates)
    ------------------------------------------------------------
    IF @subtypes_json IS NOT NULL AND @subtypes_json <> '[]'
    BEGIN
        INSERT INTO dbo.product_subitems
        (
            product_id,
            measuring_unit,
            available_unit,
            created_at,
			quantity_per_box
        )
        SELECT
            @existing_product_id,
            JSON_VALUE(j.[value], '$.measuring_unit'),
            CAST(JSON_VALUE(j.[value], '$.available_unit') AS DECIMAL(10,2)),
            GETDATE(),
			JSON_VALUE(j.[value], '$.quantity_per_box')
        FROM OPENJSON(@subtypes_json) AS j
        WHERE NOT EXISTS (
            SELECT 1
            FROM dbo.product_subitems ps
            WHERE ps.product_id     = @existing_product_id
              AND ps.measuring_unit = JSON_VALUE(j.[value], '$.measuring_unit')
              AND ps.available_unit = CAST(JSON_VALUE(j.[value], '$.available_unit') AS DECIMAL(10,2))
			  AND ps.quantity_per_box = JSON_VALUE (j.[value], '$.quantity_per_box')
            
        );
    END

    ------------------------------------------------------------
    -- 4️⃣ Return product_id
    ------------------------------------------------------------
    SELECT @existing_product_id AS product_id;
    RETURN;
END


    /* ================= FETCH ALL PRODUCTS ================= */

	IF @operation = 'fetchProductList'
BEGIN
    SELECT
        p.product_id,
        p.product_name,
        p.created_by,
        p.created_at,
        p.is_active,
        p.company_id,
		p.quantity_per_box,

        ps.sub_item_id,
        ps.measuring_unit,
        ps.available_unit

    FROM dbo.products p
    LEFT JOIN dbo.product_subitems ps
        ON ps.product_id = p.product_id

    WHERE p.company_id =  @company_id 
    ORDER BY p.product_id DESC;

    RETURN;
END





	
    /* ================= FETCH PRODUCT DETAILS ================= */
    IF @operation = 'fetchProductDetails'
    BEGIN
        SELECT *
        FROM dbo.products 
        WHERE product_id = @product_id and created_by=@created_by; 

        SELECT *
        FROM dbo.product_subitems
        WHERE product_id = @product_id
        ORDER BY sub_item_id ASC;

        RETURN;
    END


    /* ================= DELETE PRODUCT ================= */
    IF @operation = 'Delete'
    BEGIN
        DELETE FROM dbo.product_subitems
        WHERE product_id = @product_id;

        DELETE FROM dbo.products
        WHERE product_id = @product_id;

        SELECT @product_id AS product_id;
        RETURN;
    END
	/* ================= DELETE SUBTYPE (ADMIN) ================= */
IF @operation = 'DeleteSubType'
BEGIN
    DECLARE @pid INT;

    -- 1. Get product_id from subtype
    SELECT @pid = product_id
    FROM dbo.product_subitems
    WHERE sub_item_id = @sub_item_id;

    -- Safety check
    IF @pid IS NULL
    BEGIN
        RAISERROR('Invalid subtype id',16,1);
        RETURN;
    END

    -- 2. Delete the subtype
    DELETE FROM dbo.product_subitems
    WHERE sub_item_id = @sub_item_id;

    -- 3. If no subtype left → DELETE PRODUCT
    IF NOT EXISTS (
        SELECT 1 
        FROM dbo.product_subitems 
        WHERE product_id = @pid
    )
    BEGIN
        DELETE FROM dbo.products
        WHERE product_id = @pid;
    END

    SELECT @pid AS product_id;
    RETURN;
END

 IF @operation = 'productwise_report'
    BEGIN
SELECT 
    company_id,
    region_name,
    emp_name,
    product_name,
    item_total_price,
		company_name,
    order_date,
	type,
	quantity_per_box
FROM order_book.orders_location_vw
WHERE company_id =@company_id and is_delivered = 1
  AND product_name IS NOT NULL
ORDER BY 
    region_name ASC,
    emp_name ASC,
    product_name ASC,
    order_date ASC;

        RETURN;
    END

END
GO
CREATE PROCEDURE [dbo].[sp_region]
(
    @operation      NVARCHAR(50),
    @region_id      INT          = NULL,
    @region_name    NVARCHAR(100)= NULL,
    @pincode        NVARCHAR(10) = NULL,   
    @district       NVARCHAR(50) = NULL,
    @state          NVARCHAR(50) = NULL,
    @created_by     INT          = NULL,
    @company_id     NVARCHAR(20) = NULL
)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @usedTables NVARCHAR(MAX) = '';

    /* ================= INSERT ================= */
    IF @operation = 'Insert'
    BEGIN
        BEGIN TRY
            INSERT INTO region
            (
                region_name,
                pincode,
                district,
                state,
                created_by,
                company_id
            )
            VALUES
            (
                @region_name,
                @pincode,
                @district,
                @state,
                @created_by,
                @company_id
            );

            SELECT 1 AS status, 'Region inserted successfully.' AS message,
                   CAST(SCOPE_IDENTITY() AS INT) AS region_id;
        END TRY
        BEGIN CATCH
            SELECT 0 AS status, ERROR_MESSAGE() AS message, NULL AS region_id;
        END CATCH
        RETURN;
    END
	IF @operation = 'Update'
BEGIN
    BEGIN TRY
        -- Check if region is used in other tables (within the same company)
        SET @usedTables = '';

        IF EXISTS (SELECT 1 FROM shop_details WHERE region_id = @region_id AND company_id = @company_id)
            SET @usedTables = @usedTables + 'shop_details,';
        IF EXISTS (SELECT 1 FROM employee_login WHERE region_id = @region_id AND company_id = @company_id)
            SET @usedTables = @usedTables + 'employee_login,';

        -- Remove trailing comma
        IF LEN(@usedTables) > 0
            SET @usedTables = LEFT(@usedTables, LEN(@usedTables)-1);

        -- Perform the update if region exists for this company
        IF EXISTS (SELECT 1 FROM region WHERE region_id = @region_id AND company_id = @company_id)
        BEGIN
            UPDATE region
            SET
                region_name = @region_name,
                pincode     = @pincode,
                district    = @district,
                state       = @state,
                created_by  = @created_by
            WHERE region_id = @region_id 
              AND company_id = @company_id;

            -- Return message about usage + success
            IF LEN(@usedTables) > 0
            BEGIN
                SELECT 1 AS status,
                       'Region updated successfully, but used in another tables '  AS message,
                       @region_id AS region_id;
            END
            ELSE
            BEGIN
                SELECT 1 AS status, 'Region updated successfully.' AS message, @region_id AS region_id;
            END
        END
        ELSE
        BEGIN
            SELECT 0 AS status, 'Region not found for update in this company.' AS message, @region_id AS region_id;
        END
    END TRY
    BEGIN CATCH
        SELECT 0 AS status, ERROR_MESSAGE() AS message, @region_id AS region_id;
    END CATCH
END


    /* ================= FETCH ALL ================= */
    IF @operation = 'fetchRegionList'
    BEGIN
        SELECT *
        FROM region
        WHERE company_id = @company_id
        ORDER BY region_name ASC;
        RETURN;
    END

    /* ================= DELETE ================= */
    IF @operation = 'Delete'
    BEGIN
        BEGIN TRY
            -- Check if region is used in other tables
            IF EXISTS (SELECT 1 FROM shop_details WHERE region_id = @region_id)
                SET @usedTables = @usedTables + 'shop_details,';
            IF EXISTS (SELECT 1 FROM employee_login WHERE region_id = @region_id)
                SET @usedTables = @usedTables + 'employee_login,';

            IF LEN(@usedTables) > 0
            BEGIN
                SELECT 0 AS status, 
                       'Region is used in another tables '  AS message,
                       @region_id AS region_id;
                RETURN;
            END

            -- Delete region if exists
            IF EXISTS (SELECT 1 FROM region WHERE region_id = @region_id AND company_id = @company_id)
            BEGIN
                DELETE FROM region
                WHERE region_id = @region_id AND company_id = @company_id;

                SELECT 1 AS status, 'Region deleted successfully.' AS message, @region_id AS region_id;
            END
            ELSE
            BEGIN
                SELECT 0 AS status, 'Region not found for delete.' AS message, @region_id AS region_id;
            END
        END TRY
        BEGIN CATCH
            SELECT 0 AS status, ERROR_MESSAGE() AS message, @region_id AS region_id;
        END CATCH
        RETURN;
    END

END;
GO
CREATE PROCEDURE [dbo].[sp_shop_details]
(
    @operation     NVARCHAR(50),

    @shop_id       INT = NULL,
    @shop_name     NVARCHAR(50) = NULL,
    @owner_name    NVARCHAR(50) = NULL,
    @address       NVARCHAR(50) = NULL,
    @mobile_no     NVARCHAR(50) = NULL,
    @email         NVARCHAR(50) = NULL,
	@company_id    NVARCHAR(50) = NULL,
    @region_id     INT = NULL,
    @created_by    INT = NULL,
	@shop_image NVARCHAR(500) = NULL,
	  @latitude    DECIMAL(10,6) = NULL,
  @longitude   DECIMAL(10,6) = NULL,
  
    @type       INT = NULL
)
AS
BEGIN
    SET NOCOUNT ON;

    /* =============== INSERT ================= */
    IF @operation = 'Insert'
    BEGIN
        INSERT INTO shop_details
        (
            shop_name,
            owner_name,
            address,
            mobile_no,
            email,
            region_id,
            created_by,
			company_id,
			 shop_image,
			 latitude,
			 longitude,
			 type

        )
        VALUES
        (
            @shop_name,
            @owner_name,
            @address,
            @mobile_no,
            @email,
            @region_id,
            @created_by,
			@company_id,
    @shop_image,
	@latitude,
	@longitude,
	@type
        );

        -- 🔥 return auto generated shop_id
        SELECT CAST(SCOPE_IDENTITY() AS INT) AS shop_id;
        RETURN;
    END


	IF @operation = 'UpdateImage'
BEGIN
    UPDATE shop_details
    SET shop_image = @shop_image
    WHERE shop_id = @shop_id
END


    /* =============== UPDATE ================= */
    IF @operation = 'Update'
    BEGIN
        UPDATE shop_details
        SET
            shop_name  = @shop_name,
            owner_name = @owner_name,
            address    = @address,
            mobile_no  = @mobile_no,
            email      = @email,
            region_id  = @region_id
        WHERE shop_id = @shop_id;

        SELECT @shop_id AS shop_id;
        RETURN;
    END

	IF @operation = 'getShopList'
	BEGIN
SELECT 
    s.shop_id,
    s.shop_name,
    s.owner_name,
    s.address,
    s.mobile_no,
    s.email,
    s.region_id,
    s.created_by,
    s.latitude,
	s.type,
    s.longitude,
    s.company_id,
    s.active_status,
    s.shop_image AS shop_selfie,   -- renamed here
    r.region_name
FROM shop_details s
LEFT JOIN region r 
    ON s.region_id = r.region_id
WHERE s.company_id = @company_id 
AND s.active_status = 0;

	END

	IF @operation = 'employeeShopList'
	BEGIN
		 SELECT *
		FROM shop_details where company_id = @company_id AND region_id = @region_id and active_status = 0 and type = @type
		order by shop_name asc;
	END


	IF @operation = 'DeleteShop'
BEGIN
    update shop_details set active_status = 1
    WHERE shop_id = @shop_id;

    SELECT @@ROWCOUNT AS affectedRows;
END

	
END
GO
CREATE PROCEDURE [dbo].[sp_super_admin]
(
    @operation     NVARCHAR(50),
    @admin_id      INT = NULL,
    @admin_name    NVARCHAR(50) = NULL,
    @company_name  NVARCHAR(50) = NULL,
    @mobile_no     NVARCHAR(50) = NULL,
    @email         NVARCHAR(50) = NULL,
    @address       NVARCHAR(50) = NULL,
    @gstin_no      NVARCHAR(30) = NULL,
    @role_id       INT = NULL,
    @active_status INT = 0,
    @company_id    NVARCHAR(30) = NULL,
	@is_superadmin  BIT = NULL,
	@is_verified  INT = NULL,
	@payment_amount DECIMAL(10,2) = NULL,
	@payment_date DATE   = NULL,
	@is_paid INT =NULL
)
AS
BEGIN
SET NOCOUNT ON;


IF @operation = 'getAllCompanies'
	BEGIN 
		select * from login_user_vw where role_id = 1 AND is_superadmin = 1
	END

IF @operation = 'verifyCompany'
	BEGIN 
		update order_book.company 
		set is_verified = 0
		where company_id = @company_id
	END

IF @operation = 'getEmployeesByCompany'
BEGIN 
	select * from login_user_vw where company_id = @company_id
END

IF @operation = 'recordPayment'
    BEGIN
        -- Insert into payments table
        INSERT INTO order_book.payments (company_id, payment_amount, payment_date)
        VALUES (@company_id, @payment_amount, @payment_date);
 
        -- Also mark the company as paid
        UPDATE order_book.company
        SET is_paid = 1
        WHERE company_id = @company_id;
    END

IF @operation = 'toggleUser'
    BEGIN
        UPDATE order_book.company
        SET is_paid = @is_paid
        WHERE company_id = @company_id;
    END




END
GO
CREATE   PROCEDURE [order_book].[sp_orders]
    @operation VARCHAR(30),

    -- Order fields
    @employee_id INT = NULL,
    @shop_id INT = NULL,
    @order_date DATETIME2 = NULL,
    @order_total_price DECIMAL(10,2) = NULL,
	@company_id NVARCHAR(30) =NULL,
	   @orderIds NVARCHAR(MAX) = NULL,
    -- Order item fields
    @order_id INT = NULL,
    @product_id INT = NULL,
    @sub_item_id INT = NULL,
    @product_unit VARCHAR(50) = NULL,
    @price DECIMAL(10,2) = NULL,
    @quantity INT = NULL,
    @item_total_price DECIMAL(10,2) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    /* -------------------------
       INSERT INTO ORDERS
       ------------------------- */
    IF @operation = 'INSERT_ORDER'
    BEGIN
        INSERT INTO orders (
            employee_id,
            shop_id,
            order_date,
            total_price,
			company_id,
			is_delivered
        )
        VALUES (
            @employee_id,
            @shop_id,
            ISNULL(@order_date, GETDATE()),
            @order_total_price,
			@company_id,
			0
        );

        -- Return newly created order_id
        SELECT SCOPE_IDENTITY() AS order_id;
        RETURN;
    END

    /* -------------------------
       INSERT INTO ORDER ITEMS
       ------------------------- */
    IF @operation = 'INSERT_ORDER_ITEM'
    BEGIN
        INSERT INTO order_items (
            order_id,
            product_id,
            sub_item_id,
            quantity,
			price,
            total_price
        )
        VALUES (
            @order_id,
            @product_id,
            @sub_item_id,
            @quantity,
			@price,
            @item_total_price
        );

        SELECT 'SUCCESS' AS status;
        RETURN;
    END


		If @operation = 'getOrders'
	BEGIN
SELECT *
FROM order_details_vw
WHERE employee_id = @employee_id
AND MONTH(order_date) = MONTH(GETDATE())
AND YEAR(order_date) = YEAR(GETDATE());

	END

	
		If @operation = 'getOrdersLocation'
	BEGIN
		select * from orders_location_vw
		where employee_id = @employee_id  order by location_id asc
	END

	If @operation = 'getOrderList'
	BEGIN
		select * from order_details_vw where company_id = @company_id 
	END

 
IF @operation = 'markDelivered'
BEGIN
    UPDATE o
    SET 
        o.is_delivered = 1,
        o.delivered_on = d.delivered_on
    FROM orders o
    INNER JOIN OPENJSON(@orderIds)
        WITH (
            order_id INT '$.order_id',
            delivered_on DATETIME2 '$.delivered_on'
        ) d
        ON o.order_id = d.order_id
END







	
	


END;
GO
CREATE   PROCEDURE [order_book].[sp_otp]
    @operation VARCHAR(20),
    @mobile_no VARCHAR(15),
    @otp_hash VARCHAR(255) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    -----------------------------------------
    -- SEND OTP
    -----------------------------------------
    IF @operation = 'send_otp'
    BEGIN
        -- Rate limit: max 3 OTP in last 10 min
        IF (
            SELECT COUNT(*) 
            FROM otp_verification
            WHERE mobile_no = @mobile_no
            AND created_at > DATEADD(MINUTE, -10, GETDATE())
        ) >= 3
        BEGIN
            SELECT 0 AS status, 'Too many OTP requests. Try later.' AS message;
            RETURN;
        END


        -- Insert new OTP
        INSERT INTO otp_verification (
            mobile_no, otp_hash, expires_at
        )
        VALUES (
            @mobile_no,
            @otp_hash,
            DATEADD(MINUTE, 5, GETDATE()) -- 5 min expiry
        );

        SELECT 1 AS status, 'OTP sent successfully' AS message;
    END

    -----------------------------------------
    -- VERIFY OTP
    -----------------------------------------
    ELSE IF @operation = 'verify_otp'
    BEGIN
        DECLARE @id INT,
                @db_otp_hash VARCHAR(255),
                @expires_at DATETIME,
                @attempts INT,
                @is_verified BIT;

        -- Get latest OTP
        SELECT TOP 1
            @id = id,
            @db_otp_hash = otp_hash,
            @expires_at = expires_at,
            @attempts = attempts,
            @is_verified = is_verified
        FROM otp_verification
        WHERE mobile_no = @mobile_no
        ORDER BY created_at DESC;

        IF @id IS NULL
        BEGIN
            SELECT 0 AS status, 'OTP not found' AS message;
            RETURN;
        END


        IF @expires_at < GETDATE()
        BEGIN
            SELECT 0 AS status, 'OTP expired' AS message;
            RETURN;
        END

        IF @attempts >= 5
        BEGIN
            SELECT 0 AS status, 'Too many attempts. Try again later.' AS message;
            RETURN;
        END

        -- Return hash to Node.js for comparison
        SELECT 
            1 AS status,
            @id AS otp_id,
            @db_otp_hash AS otp_hash,
            @attempts AS attempts;
    END

    -----------------------------------------
    -- UPDATE ATTEMPTS
    -----------------------------------------
    ELSE IF @operation = 'update_attempt'
    BEGIN
        UPDATE otp_verification
        SET attempts = attempts + 1
        WHERE mobile_no = @mobile_no;

        SELECT 1 AS status;
    END

    -----------------------------------------
    -- MARK VERIFIED
    -----------------------------------------
    ELSE IF @operation = 'mark_verified'
    BEGIN
        DELETE FROM otp_verification 
        WHERE mobile_no = @mobile_no;

        SELECT 1 AS status;
    END
END
GO
-- Seed roles the app hard-codes (frontend splash_screen.dart / otp_screen.dart):
-- 1 = admin, 2 = employee (field sales), 3 = distributor / godown staff.
-- Names are labels only; code keys on role_id. Check them against prod's
-- dbo.role rows if they ever matter.
IF NOT EXISTS (SELECT 1 FROM dbo.role)
BEGIN
    SET IDENTITY_INSERT dbo.role ON;
    INSERT INTO dbo.role (role_id, role) VALUES (1, N'Admin'), (2, N'Employee'), (3, N'Distributor');
    SET IDENTITY_INSERT dbo.role OFF;
END
GO
