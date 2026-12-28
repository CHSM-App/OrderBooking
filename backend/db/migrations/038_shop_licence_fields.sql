-- 038_shop_licence_fields: a WhatsApp number apart from the calling number
-- (mobile_no), and the shop's FSSAI and trade licence numbers. All optional.
-- Used by: src/services/shops.js (create, and PUT /api/shops/:id).
IF COL_LENGTH('dbo.shop_details', 'whatsapp_no') IS NULL
    ALTER TABLE dbo.shop_details ADD
        whatsapp_no NVARCHAR(50) NULL,
        fssai_no    NVARCHAR(14) NULL,
        licence_no  NVARCHAR(50) NULL;
GO
