-- 031_targets: monthly targets per SO/ASM (FEATURE_PLAN.md Phase 9). A
-- value target, an optional count of new outlets and optional pieces per
-- product. Achievement is computed (src/services/targets.js), never stored:
-- from invoices while invoicing is on, else from orders.
IF OBJECT_ID('order_book.targets') IS NULL
CREATE TABLE order_book.targets (
    target_id          INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_targets PRIMARY KEY,
    company_id         NVARCHAR(30)  NOT NULL,
    employee_id        INT           NOT NULL,
    month              CHAR(7)       NOT NULL,   -- 'YYYY-MM'
    value_target       DECIMAL(14,2) NULL,
    new_outlets_target INT           NULL,
    created_at         DATETIME2     NOT NULL CONSTRAINT DF_targets_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT UQ_targets_employee_month UNIQUE (company_id, employee_id, month),
    CONSTRAINT FK_targets_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_targets_employee FOREIGN KEY (employee_id) REFERENCES dbo.employee_login (emp_id),
    CONSTRAINT CK_targets_month CHECK (month LIKE '[2][0-9][0-9][0-9]-[01][0-9]'),
    CONSTRAINT CK_targets_values CHECK (ISNULL(value_target, 0) >= 0 AND ISNULL(new_outlets_target, 0) >= 0)
);
GO
IF OBJECT_ID('order_book.target_products') IS NULL
CREATE TABLE order_book.target_products (
    target_id     INT NOT NULL,
    product_id    INT NOT NULL,
    pieces_target INT NOT NULL,
    CONSTRAINT PK_target_products PRIMARY KEY (target_id, product_id),
    CONSTRAINT FK_target_products_target FOREIGN KEY (target_id) REFERENCES order_book.targets (target_id) ON DELETE CASCADE,
    CONSTRAINT FK_target_products_product FOREIGN KEY (product_id) REFERENCES dbo.products (product_id),
    CONSTRAINT CK_target_products_pieces CHECK (pieces_target > 0)
);
GO
