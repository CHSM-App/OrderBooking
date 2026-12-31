-- 042_order_source_phone: an order taken over a phone call (no shop visit,
-- no location check), source 'phone'. Used by: src/routes/orders.js (POST /,
-- the only source a request may set), the order JSON (source).
ALTER TABLE order_book.orders DROP CONSTRAINT IF EXISTS CK_orders_source;
GO
ALTER TABLE order_book.orders WITH CHECK ADD CONSTRAINT CK_orders_source
    CHECK (source IN ('field', 'portal', 'quotation', 'phone'));
GO
