-- 015_company_settings: the company profile for printed documents and the
-- feature switches (FEATURE_PLAN.md Phase 0). Every switch defaults to off,
-- except staff_can_edit_price (today's behaviour), so existing companies see
-- no change. Used by: src/services/settings.js (GET/PUT /api/settings); later
-- phases read the switches. print_settings is JSON, shaped only by
-- src/lib/printSettings.js; NULL means its defaults.
ALTER TABLE order_book.company ALTER COLUMN company_name NVARCHAR(100) NULL;
GO
ALTER TABLE order_book.company ALTER COLUMN address NVARCHAR(250) NULL;
GO
IF COL_LENGTH('order_book.company', 'state_code') IS NULL
    ALTER TABLE order_book.company ADD
        state_code CHAR(2)       NULL,   -- from the GSTIN when there is one
        phone      NVARCHAR(15)  NULL,
        email      NVARCHAR(100) NULL,
        fssai_no   NVARCHAR(14)  NULL,
        logo_url   NVARCHAR(500) NULL,
        upi_id     NVARCHAR(64)  NULL;
GO
IF COL_LENGTH('order_book.company', 'gst_enabled') IS NULL
    ALTER TABLE order_book.company ADD
        gst_enabled            BIT NOT NULL CONSTRAINT DF_company_gst_enabled DEFAULT 0,
        invoicing_enabled      BIT NOT NULL CONSTRAINT DF_company_invoicing_enabled DEFAULT 0,
        van_sales_enabled      BIT NOT NULL CONSTRAINT DF_company_van_sales_enabled DEFAULT 0,
        inventory_enabled      BIT NOT NULL CONSTRAINT DF_company_inventory_enabled DEFAULT 0,
        batch_tracking_enabled BIT NOT NULL CONSTRAINT DF_company_batch_tracking_enabled DEFAULT 0,
        round_off_enabled      BIT NOT NULL CONSTRAINT DF_company_round_off_enabled DEFAULT 0,
        staff_can_edit_price   BIT NOT NULL CONSTRAINT DF_company_staff_can_edit_price DEFAULT 1,
        -- GST rule 46: an invoice number is at most 16 characters (Phase 2).
        invoice_prefix         NVARCHAR(6) NOT NULL CONSTRAINT DF_company_invoice_prefix DEFAULT 'INV',
        print_settings         NVARCHAR(MAX) NULL,
        ta_rate_per_km         DECIMAL(6,2) NULL;   -- travel allowance, Phase 6
GO
-- The switch dependencies, enforced here as well as in the API.
-- (The GSTIN's checksum is checked by the API; here only that there is one.)
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_company_gst_needs_gstin')
    ALTER TABLE order_book.company WITH CHECK ADD CONSTRAINT CK_company_gst_needs_gstin
        CHECK (gst_enabled = 0 OR gstin_no IS NOT NULL);
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_company_van_needs_invoicing')
    ALTER TABLE order_book.company WITH CHECK ADD CONSTRAINT CK_company_van_needs_invoicing
        CHECK (van_sales_enabled = 0 OR invoicing_enabled = 1);
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_company_batches_need_inventory')
    ALTER TABLE order_book.company WITH CHECK ADD CONSTRAINT CK_company_batches_need_inventory
        CHECK (batch_tracking_enabled = 0 OR inventory_enabled = 1);
GO
-- New audit events. Keep in sync with EVENTS in src/lib/audit.js.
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
    'company.verify', 'company.set_paid', 'payment.record',
    'settings.update', 'settings.logo'));
GO
