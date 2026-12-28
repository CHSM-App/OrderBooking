-- 039_van_stock: stock on each field employee's vehicle (FEATURE_PLAN.md
-- Phase 9 "van stock"). Used by: src/services/vanStock.js, src/services/stock.js.
-- Part of the company stock: product_subitems.stock_qty stays the total, and
-- the godown holds the total less what the vans hold (positive balances).
-- A van's stock is SUM(qty) of its rows, so what is left carries into the
-- next day by itself. A van is tracked from its first load.
IF OBJECT_ID('order_book.van_stock_movements') IS NULL
CREATE TABLE order_book.van_stock_movements (
    movement_id     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_van_stock_movements PRIMARY KEY,
    company_id      NVARCHAR(30)  NOT NULL,
    employee_id     INT           NOT NULL,   -- whose van (employee_login.emp_id)
    sub_item_id     INT           NOT NULL,
    qty             DECIMAL(12,3) NOT NULL,   -- signed pieces: + onto the van, - off it
    type            NVARCHAR(10)  NOT NULL,
    ref_type        NVARCHAR(15)  NULL,       -- invoice | credit_note; NULL for loads
    ref_id          INT           NULL,
    movement_date   DATE          NOT NULL,   -- IST business date
    created_by_kind NVARCHAR(10)  NULL,
    created_by_id   INT           NULL,
    note            NVARCHAR(200) NULL,
    created_at      DATETIME2     NOT NULL CONSTRAINT DF_van_stock_movements_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_van_stock_movements_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_van_stock_movements_employee FOREIGN KEY (employee_id) REFERENCES dbo.employee_login (emp_id),
    CONSTRAINT FK_van_stock_movements_unit FOREIGN KEY (sub_item_id) REFERENCES dbo.product_subitems (sub_item_id) ON DELETE CASCADE,
    CONSTRAINT CK_van_stock_movements_type CHECK (type IN ('load', 'unload', 'sale', 'cancel', 'return', 'count'))
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_van_stock_movements_van')
    CREATE INDEX IX_van_stock_movements_van ON order_book.van_stock_movements (company_id, employee_id, sub_item_id, movement_date);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_van_stock_movements_ref')
    CREATE INDEX IX_van_stock_movements_ref ON order_book.van_stock_movements (ref_type, ref_id);
GO
