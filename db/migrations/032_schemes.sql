-- 032_schemes: trade schemes (FEATURE_PLAN.md Phase 9), applied by the money
-- engine on every priced order, quotation, portal order and van sale
-- (src/lib/schemes.js, mirrored in frontend/lib/core/schemes.dart).
--   free      for every buy_qty of a unit, free_qty of free_sub_item_id
--             (default the same unit) as a price-0 line
--   qty_pct   a % off the line by quantity slab: slabs [{ min, pct }]
--   per_box   amount rupees off each full box of the line
--   value_pct a % off the whole order by order value slab: slabs [{ min, pct }]
-- Quantities count boxes (pieces for a unit without a box size). Scope:
-- region_id and outlet_type (null = all), between starts_on and ends_on.
-- No foreign keys to units: a unit can be removed (DELETE /api/products/subtypes).
IF OBJECT_ID('order_book.schemes') IS NULL
CREATE TABLE order_book.schemes (
    scheme_id        INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_schemes PRIMARY KEY,
    company_id       NVARCHAR(30)  NOT NULL,
    name             NVARCHAR(80)  NOT NULL,
    kind             NVARCHAR(10)  NOT NULL,
    product_id       INT           NULL,      -- any unit of this product (qty_pct, per_box)
    sub_item_id      INT           NULL,      -- this unit
    buy_qty          INT           NULL,
    free_sub_item_id INT           NULL,
    free_qty         INT           NULL,
    slabs            NVARCHAR(400) NULL,      -- JSON [{ min, pct }], highest min reached wins
    amount           DECIMAL(10,2) NULL,
    region_id        INT           NULL,
    outlet_type      TINYINT       NULL,      -- 1 shops, 2 distributors
    starts_on        DATE          NOT NULL,
    ends_on          DATE          NULL,
    is_active        BIT           NOT NULL CONSTRAINT DF_schemes_active DEFAULT 1,
    created_at       DATETIME2     NOT NULL CONSTRAINT DF_schemes_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_schemes_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_schemes_product FOREIGN KEY (product_id) REFERENCES dbo.products (product_id),
    CONSTRAINT FK_schemes_region FOREIGN KEY (region_id) REFERENCES dbo.region (region_id),
    CONSTRAINT CK_schemes_kind CHECK (kind IN ('free', 'qty_pct', 'per_box', 'value_pct')),
    CONSTRAINT CK_schemes_free CHECK (kind <> 'free' OR (sub_item_id IS NOT NULL AND buy_qty > 0 AND free_qty > 0)),
    CONSTRAINT CK_schemes_slabs CHECK (kind NOT IN ('qty_pct', 'value_pct') OR ISJSON(slabs) = 1),
    CONSTRAINT CK_schemes_amount CHECK (kind <> 'per_box' OR amount > 0),
    CONSTRAINT CK_schemes_target CHECK (kind = 'value_pct' OR sub_item_id IS NOT NULL OR product_id IS NOT NULL),
    CONSTRAINT CK_schemes_dates CHECK (ends_on IS NULL OR ends_on >= starts_on)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_schemes_company_active')
    CREATE INDEX IX_schemes_company_active ON order_book.schemes (company_id, is_active, starts_on);
GO
-- The scheme behind a line: its discount, or a free line (price 0).
IF COL_LENGTH('order_book.order_items', 'scheme_id') IS NULL
    ALTER TABLE order_book.order_items ADD scheme_id INT NULL;
GO
IF COL_LENGTH('order_book.invoice_items', 'scheme_id') IS NULL
    ALTER TABLE order_book.invoice_items ADD scheme_id INT NULL;
GO
