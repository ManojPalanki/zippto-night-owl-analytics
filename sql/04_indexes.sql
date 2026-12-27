USE Zippto_Night_Owl;
GO
-- Index common analytical filters without creating duplicates on rerun.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name='IX_fact_orders_date_band' AND object_id=OBJECT_ID('dbo.fact_orders'))
CREATE INDEX IX_fact_orders_date_band ON dbo.fact_orders(order_date,hour_band,city) INCLUDE(gmv,net_gmv,refund_amount,customer_id);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name='IX_fact_orders_store_date' AND object_id=OBJECT_ID('dbo.fact_orders'))
CREATE INDEX IX_fact_orders_store_date ON dbo.fact_orders(store_id,order_date,hour_band);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name='IX_fact_orders_customer' AND object_id=OBJECT_ID('dbo.fact_orders'))
CREATE INDEX IX_fact_orders_customer ON dbo.fact_orders(customer_id,order_date,hour_band);
GO
