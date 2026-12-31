-- Rollback 043_daily_expenses. Every daily expense entry is lost.
DROP TABLE IF EXISTS order_book.daily_expenses;
GO
