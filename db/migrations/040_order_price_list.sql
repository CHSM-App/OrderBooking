-- 040_order_price_list: the price list an order was priced with, picked per
-- order (defaults to the shop's list). NULL = plain unit prices. Used by:
-- src/services/orders.js (priceLines, insertOrder, the order JSON), and
-- through it quotations.js and invoices.js (van sales).
IF COL_LENGTH('order_book.orders', 'price_list_id') IS NULL
    ALTER TABLE order_book.orders ADD price_list_id INT NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_orders_price_list')
    ALTER TABLE order_book.orders WITH CHECK ADD CONSTRAINT FK_orders_price_list
        FOREIGN KEY (price_list_id) REFERENCES order_book.price_lists (price_list_id);
GO
