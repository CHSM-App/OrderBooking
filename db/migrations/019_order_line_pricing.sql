-- 019_order_line_pricing: what the money engine (src/lib/money.js) works out
-- for each order line and order, kept as a snapshot (FEATURE_PLAN.md Phase 1).
-- Used by: src/services/orders.js. Every column defaults to "no discount, no
-- tax", so rows written before this migration read exactly as they did.
-- Order status is derived, never stored: cancelled -> delivered -> invoiced -> booked.
-- invoice_id gets its foreign key in 020_invoices.
IF COL_LENGTH('order_book.order_items', 'loose_qty') IS NULL
    ALTER TABLE order_book.order_items ADD
        loose_qty       INT           NOT NULL CONSTRAINT DF_order_items_loose_qty DEFAULT 0,  -- pieces beyond whole boxes
        qty_per_box     INT           NULL,          -- snapshot of the box size used
        list_price      DECIMAL(10,2) NULL,          -- the catalogue / price-list price at the time
        discount_pct    DECIMAL(5,2)  NOT NULL CONSTRAINT DF_order_items_discount_pct DEFAULT 0,  -- the line's own %
        line_discount_amount DECIMAL(12,2) NOT NULL CONSTRAINT DF_order_items_line_discount_amount DEFAULT 0, -- the line's own ₹, as entered
        discount_amount DECIMAL(12,2) NOT NULL CONSTRAINT DF_order_items_discount_amount DEFAULT 0, -- all ₹ off this line (line + share of order discount)
        tax_rate        DECIMAL(5,2)  NULL,          -- NULL = untaxed
        hsn_code        NVARCHAR(8)   NULL,
        taxable_amount  DECIMAL(12,2) NULL,
        tax_amount      DECIMAL(12,2) NOT NULL CONSTRAINT DF_order_items_tax_amount DEFAULT 0;
GO
IF COL_LENGTH('order_book.orders', 'subtotal') IS NULL
    ALTER TABLE order_book.orders ADD
        subtotal        DECIMAL(12,2) NULL,          -- before discounts and tax
        -- The order discount as entered (% or ₹), so an invoice can re-price
        -- the order with changed quantities exactly as the engine did.
        order_discount_pct    DECIMAL(5,2)  NOT NULL CONSTRAINT DF_orders_order_discount_pct DEFAULT 0,
        order_discount_amount DECIMAL(12,2) NOT NULL CONSTRAINT DF_orders_order_discount_amount DEFAULT 0,
        discount_amount DECIMAL(12,2) NOT NULL CONSTRAINT DF_orders_discount_amount DEFAULT 0,   -- all discounts
        tax_amount      DECIMAL(12,2) NOT NULL CONSTRAINT DF_orders_tax_amount DEFAULT 0,
        charges_amount  DECIMAL(12,2) NOT NULL CONSTRAINT DF_orders_charges_amount DEFAULT 0,
        notes           NVARCHAR(500) NULL,
        cancelled_at    DATETIME2     NULL,          -- UTC
        cancel_reason   NVARCHAR(200) NULL,
        invoice_id      INT           NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_order_items_loose_qty')
    ALTER TABLE order_book.order_items WITH CHECK ADD CONSTRAINT CK_order_items_loose_qty CHECK (loose_qty >= 0);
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
    'order.create', 'order.deliver', 'order.cancel',
    'company.verify', 'company.set_paid', 'payment.record',
    'settings.update', 'settings.logo',
    'price_list.save', 'price_list.delete'));
GO
