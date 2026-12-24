-- Rollback 015_company_settings. Refuses, with the reason, when data would not
-- fit the old shape, instead of failing mid-way.
IF EXISTS (SELECT 1 FROM dbo.audit_logs WHERE event_type IN ('settings.update', 'settings.logo'))
    THROW 50015, 'Cannot restore CK_audit_logs_event_type: audit_logs has settings.* rows. Delete them first if you really mean to roll back.', 1;
GO
IF EXISTS (SELECT 1 FROM order_book.company WHERE LEN(company_name) > 50 OR LEN(address) > 50)
    THROW 50015, 'Cannot narrow company_name/address back to 50 characters: some companies have longer values.', 1;
GO
ALTER TABLE dbo.audit_logs DROP CONSTRAINT IF EXISTS CK_audit_logs_event_type;
GO
ALTER TABLE dbo.audit_logs WITH CHECK ADD CONSTRAINT CK_audit_logs_event_type CHECK (event_type IN (
    'auth.login', 'auth.locked', 'auth.register', 'auth.token_reuse',
    'admin.create', 'admin.update', 'admin.delete',
    'employee.create', 'employee.update', 'employee.toggle_active', 'employee.id_proof',
    'region.create', 'region.update', 'region.delete',
    'shop.create', 'shop.update', 'shop.delete',
    'product.save', 'product.subtype_delete',
    'order.create', 'order.deliver',
    'company.verify', 'company.set_paid', 'payment.record'));
GO
ALTER TABLE order_book.company DROP CONSTRAINT IF EXISTS CK_company_gst_needs_gstin;
ALTER TABLE order_book.company DROP CONSTRAINT IF EXISTS CK_company_van_needs_invoicing;
ALTER TABLE order_book.company DROP CONSTRAINT IF EXISTS CK_company_batches_need_inventory;
GO
ALTER TABLE order_book.company DROP CONSTRAINT IF EXISTS DF_company_gst_enabled;
ALTER TABLE order_book.company DROP CONSTRAINT IF EXISTS DF_company_invoicing_enabled;
ALTER TABLE order_book.company DROP CONSTRAINT IF EXISTS DF_company_van_sales_enabled;
ALTER TABLE order_book.company DROP CONSTRAINT IF EXISTS DF_company_inventory_enabled;
ALTER TABLE order_book.company DROP CONSTRAINT IF EXISTS DF_company_batch_tracking_enabled;
ALTER TABLE order_book.company DROP CONSTRAINT IF EXISTS DF_company_round_off_enabled;
ALTER TABLE order_book.company DROP CONSTRAINT IF EXISTS DF_company_staff_can_edit_price;
ALTER TABLE order_book.company DROP CONSTRAINT IF EXISTS DF_company_invoice_prefix;
GO
IF COL_LENGTH('order_book.company', 'gst_enabled') IS NOT NULL
    ALTER TABLE order_book.company DROP COLUMN
        gst_enabled, invoicing_enabled, van_sales_enabled, inventory_enabled, batch_tracking_enabled,
        round_off_enabled, staff_can_edit_price, invoice_prefix, print_settings, ta_rate_per_km;
GO
IF COL_LENGTH('order_book.company', 'state_code') IS NOT NULL
    ALTER TABLE order_book.company DROP COLUMN state_code, phone, email, fssai_no, logo_url, upi_id;
GO
ALTER TABLE order_book.company ALTER COLUMN company_name NVARCHAR(50) NULL;
GO
ALTER TABLE order_book.company ALTER COLUMN address NVARCHAR(50) NULL;
GO
