-- 018_price_lists: "Wholesale", "Retail", "Key accounts" (FEATURE_PLAN.md
-- Phase 1, ported from Billing migration 059). A list is an optional %
-- adjustment on each unit's price plus fixed prices for chosen units. A shop
-- uses at most one list (shop_details.price_list_id, added by 016).
-- Used by: src/services/priceLists.js, src/services/orders.js (list price).
-- Lists are soft-deleted (is_active = 0) and their shops are unassigned.
IF OBJECT_ID('order_book.price_lists') IS NULL
CREATE TABLE order_book.price_lists (
    price_list_id INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_price_lists PRIMARY KEY,
    company_id    NVARCHAR(30) NOT NULL,
    name          NVARCHAR(60) NOT NULL,
    adjust_pct    DECIMAL(6,2) NULL,   -- e.g. -5 = 5% below each unit's price
    is_active     BIT          NOT NULL CONSTRAINT DF_price_lists_is_active DEFAULT 1,
    created_at    DATETIME2    NOT NULL CONSTRAINT DF_price_lists_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_price_lists_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT CK_price_lists_adjust_pct CHECK (adjust_pct IS NULL OR adjust_pct BETWEEN -90 AND 500)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_price_lists_company_name')
    CREATE UNIQUE INDEX UQ_price_lists_company_name ON order_book.price_lists (company_id, name) WHERE is_active = 1;
GO
-- A fixed price for one unit. Deleting the unit deletes its fixed prices.
IF OBJECT_ID('order_book.price_list_items') IS NULL
CREATE TABLE order_book.price_list_items (
    price_list_id INT           NOT NULL,
    sub_item_id   INT           NOT NULL,
    price         DECIMAL(12,2) NOT NULL,
    CONSTRAINT PK_price_list_items PRIMARY KEY (price_list_id, sub_item_id),
    CONSTRAINT FK_price_list_items_list FOREIGN KEY (price_list_id)
        REFERENCES order_book.price_lists (price_list_id) ON DELETE CASCADE,
    CONSTRAINT FK_price_list_items_unit FOREIGN KEY (sub_item_id)
        REFERENCES dbo.product_subitems (sub_item_id) ON DELETE CASCADE,
    CONSTRAINT CK_price_list_items_price CHECK (price >= 0)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_shop_details_price_list')
    ALTER TABLE dbo.shop_details WITH CHECK ADD CONSTRAINT FK_shop_details_price_list
        FOREIGN KEY (price_list_id) REFERENCES order_book.price_lists (price_list_id);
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
    'settings.update', 'settings.logo',
    'price_list.save', 'price_list.delete'));
GO
