-- Rollback 044_push_tokens. Phones get no pushes until they register again.
DROP TABLE IF EXISTS order_book.push_tokens;
GO
