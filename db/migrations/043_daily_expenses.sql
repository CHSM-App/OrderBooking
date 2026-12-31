-- 043_daily_expenses: a day's spend as a name and an amount (petrol, tea,
-- loading), saved as it is: no approval (claims, migration 026, are for
-- reimbursements). employee_id: whose it is, a field user (for the owner in
-- field mode, their field account). admin_id: the owner who typed it, in the
-- office (employee_id NULL) or in field mode. Rows are never changed or
-- deleted, so a row is its own record (no audit event).
-- Used by: src/services/dailyExpenses.js.
IF OBJECT_ID('order_book.daily_expenses') IS NULL
CREATE TABLE order_book.daily_expenses (
    expense_id    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_daily_expenses PRIMARY KEY,
    company_id    NVARCHAR(30)  NOT NULL,
    expense_date  DATE          NOT NULL,   -- the day it was added (IST)
    title         NVARCHAR(100) NOT NULL,
    amount        DECIMAL(10,2) NOT NULL,
    employee_id   INT           NULL,
    admin_id      INT           NULL,
    client_id     NVARCHAR(64)  NULL,       -- a retried save is not added twice
    created_at    DATETIME2     NOT NULL CONSTRAINT DF_daily_expenses_created_at DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_daily_expenses_company FOREIGN KEY (company_id) REFERENCES order_book.company (company_id),
    CONSTRAINT FK_daily_expenses_employee FOREIGN KEY (employee_id) REFERENCES dbo.employee_login (emp_id),
    CONSTRAINT FK_daily_expenses_admin FOREIGN KEY (admin_id) REFERENCES dbo.admin_login (admin_id),
    CONSTRAINT CK_daily_expenses_amount CHECK (amount > 0),
    CONSTRAINT CK_daily_expenses_whose CHECK (employee_id IS NOT NULL OR admin_id IS NOT NULL)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UQ_daily_expenses_client_id')
    CREATE UNIQUE INDEX UQ_daily_expenses_client_id ON order_book.daily_expenses (company_id, client_id)
        WHERE client_id IS NOT NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_daily_expenses_company')
    CREATE INDEX IX_daily_expenses_company ON order_book.daily_expenses (company_id, expense_date);
GO
