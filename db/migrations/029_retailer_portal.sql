-- 029_retailer_portal: the shop's own ordering link, and quotations
-- (FEATURE_PLAN.md Phase 8; Billing Software public_store.js,
-- online_orders.js, quotations.js). Used by: src/services/portal.js,
-- src/routes/portal.js, src/routes/portalOrders.js, src/services/quotations.js.
-- Off by default: a company turns "Retailer ordering" on in settings.
IF COL_LENGTH('order_book.company', 'portal_enabled') IS NULL
    ALTER TABLE order_book.company ADD portal_enabled BIT NOT NULL CONSTRAINT DF_company_portal_enabled DEFAULT 0;
GO
-- A random 16-character key per shop, like invoices.receipt_token. The link
-- only names the shop: the OTP sent to the shop's own mobile proves it is the
-- shop. A new key ends every session opened with the old one.
IF COL_LENGTH('dbo.shop_details', 'portal_token') IS NULL
    ALTER TABLE dbo.shop_details ADD portal_token CHAR(16) NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_shop_details_portal_token')
    CREATE UNIQUE INDEX UQ_shop_details_portal_token ON dbo.shop_details (portal_token) WHERE portal_token IS NOT NULL;
GO
-- Where an order came from: the app (field), the shop's link, or a quotation.
IF COL_LENGTH('order_book.orders', 'source') IS NULL
    ALTER TABLE order_book.orders ADD source NVARCHAR(10) NOT NULL CONSTRAINT DF_orders_source DEFAULT 'field';
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_orders_source')
    ALTER TABLE order_book.orders WITH CHECK ADD CONSTRAINT CK_orders_source CHECK (source IN ('field', 'portal', 'quotation'));
GO
-- An order the shop placed from its link. Nothing reaches the books until an
-- admin accepts it; that creates a normal order in an SO's name (order_id).
IF OBJECT_ID('order_book.portal_orders') IS NULL
CREATE TABLE order_book.portal_orders (
    portal_order_id INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_portal_orders PRIMARY KEY,
    company_id      NVARCHAR(30)  NOT NULL,
    shop_id         INT           NOT NULL,
    items           NVARCHAR(MAX) NOT NULL,   -- JSON [{ product_id, sub_item_id, quantity, loose_qty }]
    notes           NVARCHAR(500) NULL,
    total           DECIMAL(12,2) NOT NULL,   -- at the shop's prices when placed; priced again on accepting
    status          NVARCHAR(10)  NOT NULL CONSTRAINT DF_portal_orders_status DEFAULT 'pending',
    order_id        INT           NULL,
    decided_by      INT           NULL,       -- admin_login.admin_id
    decided_at      DATETIME2     NULL,
    reject_reason   NVARCHAR(200) NULL,
    created_at      DATETIME2     NOT NULL CONSTRAINT DF_portal_orders_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_portal_orders_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_portal_orders_shop FOREIGN KEY (shop_id) REFERENCES dbo.shop_details (shop_id),
    CONSTRAINT FK_portal_orders_order FOREIGN KEY (order_id) REFERENCES order_book.orders (order_id),
    CONSTRAINT CK_portal_orders_status CHECK (status IN ('pending', 'accepted', 'rejected', 'cancelled')),
    CONSTRAINT CK_portal_orders_items CHECK (ISJSON(items) = 1)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_portal_orders_company_status')
    CREATE INDEX IX_portal_orders_company_status ON order_book.portal_orders (company_id, status, portal_order_id DESC);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_portal_orders_shop')
    CREATE INDEX IX_portal_orders_shop ON order_book.portal_orders (shop_id, portal_order_id DESC);
GO
-- Quotations (Billing quotations.js): a priced order kept for a shop;
-- converting it places the order. QT/yy/nnnn per company and financial year.
IF OBJECT_ID('order_book.quotations') IS NULL
CREATE TABLE order_book.quotations (
    quotation_id    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_quotations PRIMARY KEY,
    company_id      NVARCHAR(30)  NOT NULL,
    quotation_no    NVARCHAR(16)  NOT NULL,
    fy              SMALLINT      NOT NULL,
    seq             INT           NOT NULL,
    quotation_date  DATE          NOT NULL,
    valid_until     DATE          NULL,
    shop_id         INT           NOT NULL,
    employee_id     INT           NOT NULL,   -- the order goes in this SO's name
    created_by_kind NVARCHAR(10)  NOT NULL,   -- admin | employee
    created_by_id   INT           NOT NULL,
    body            NVARCHAR(MAX) NOT NULL,   -- JSON: priced lines, order discount, notes
    subtotal        DECIMAL(12,2) NOT NULL,
    discount_amount DECIMAL(12,2) NOT NULL,
    tax_amount      DECIMAL(12,2) NOT NULL,
    total           DECIMAL(12,2) NOT NULL,
    status          NVARCHAR(10)  NOT NULL CONSTRAINT DF_quotations_status DEFAULT 'open',
    order_id        INT           NULL,
    share_token     CHAR(16)      NOT NULL,   -- the public page /q/:token
    created_at      DATETIME2     NOT NULL CONSTRAINT DF_quotations_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT UQ_quotations_no UNIQUE (company_id, fy, seq),
    CONSTRAINT UQ_quotations_token UNIQUE (share_token),
    CONSTRAINT FK_quotations_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_quotations_shop FOREIGN KEY (shop_id) REFERENCES dbo.shop_details (shop_id),
    CONSTRAINT FK_quotations_employee FOREIGN KEY (employee_id) REFERENCES dbo.employee_login (emp_id),
    CONSTRAINT FK_quotations_order FOREIGN KEY (order_id) REFERENCES order_book.orders (order_id),
    CONSTRAINT CK_quotations_status CHECK (status IN ('open', 'converted', 'cancelled')),
    CONSTRAINT CK_quotations_body CHECK (ISJSON(body) = 1)
);
GO
-- The shop itself acts through its link (sign-in, placing an order).
ALTER TABLE dbo.audit_logs DROP CONSTRAINT IF EXISTS CK_audit_logs_actor_kind;
GO
ALTER TABLE dbo.audit_logs WITH CHECK ADD CONSTRAINT CK_audit_logs_actor_kind
    CHECK (actor_kind IN ('admin', 'employee', 'superadmin', 'system', 'shop'));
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
    'price_list.save', 'price_list.delete',
    'invoice.create', 'invoice.cancel', 'invoice.series_release',
    'receipt.create', 'receipt.cancel',
    'credit_note.create', 'credit_note.cancel',
    'stock.adjust',
    'purchase.create', 'purchase.update', 'purchase.delete',
    'expense.create', 'expense.approve', 'expense.reject',
    'company.plan', 'account.delete_request', 'account.delete_cancel', 'terms.accept',
    'portal.link', 'portal.login', 'portal.order', 'portal.accept', 'portal.reject',
    'quotation.create', 'quotation.convert', 'quotation.cancel'));
GO
