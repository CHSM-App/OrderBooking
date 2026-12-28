-- Rollback 038_shop_licence_fields.
IF COL_LENGTH('dbo.shop_details', 'whatsapp_no') IS NOT NULL
    ALTER TABLE dbo.shop_details DROP COLUMN whatsapp_no, fssai_no, licence_no;
GO
