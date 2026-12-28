-- Rollback 039_van_stock. Refuses while van stock history exists.
IF OBJECT_ID('order_book.van_stock_movements') IS NOT NULL AND EXISTS (SELECT 1 FROM order_book.van_stock_movements)
    THROW 50039, 'Cannot roll back 039_van_stock: van stock movements exist.', 1;
GO
DROP TABLE IF EXISTS order_book.van_stock_movements;
GO
