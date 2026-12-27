-- Create the analytical database without deleting existing objects or data.
IF DB_ID(N'Zippto_Night_Owl') IS NULL CREATE DATABASE Zippto_Night_Owl;
GO
USE Zippto_Night_Owl;
GO
IF OBJECT_ID('dbo.dim_customer','U') IS NULL
CREATE TABLE dbo.dim_customer(customer_id varchar(20) PRIMARY KEY, city varchar(30) NOT NULL, signup_date date NOT NULL);
IF OBJECT_ID('dbo.dim_store','U') IS NULL
CREATE TABLE dbo.dim_store(store_id varchar(20) PRIMARY KEY, city varchar(30) NOT NULL, night_enabled bit NOT NULL);
IF OBJECT_ID('dbo.dim_rider','U') IS NULL
CREATE TABLE dbo.dim_rider(rider_id varchar(20) PRIMARY KEY, city varchar(30) NOT NULL);
IF OBJECT_ID('dbo.dim_experiment','U') IS NULL
CREATE TABLE dbo.dim_experiment(customer_id varchar(20) PRIMARY KEY REFERENCES dbo.dim_customer(customer_id),
 experiment_group varchar(20) NOT NULL CHECK(experiment_group IN ('control','free_delivery')), assigned_at date NOT NULL);
IF OBJECT_ID('dbo.dim_date','U') IS NULL
CREATE TABLE dbo.dim_date(order_date date PRIMARY KEY, week_number int NOT NULL, week_start date NOT NULL);
IF OBJECT_ID('dbo.dim_rider_cost','U') IS NULL
CREATE TABLE dbo.dim_rider_cost([hour] int PRIMARY KEY CHECK([hour] BETWEEN 0 AND 23), rider_cost_per_order decimal(12,2) NOT NULL);
IF OBJECT_ID('dbo.cost_assumptions','U') IS NULL
CREATE TABLE dbo.cost_assumptions(config_id int PRIMARY KEY CHECK(config_id=1),
 gross_margin_on_goods decimal(9,6) NOT NULL, packaging_cost_per_order decimal(12,2) NOT NULL,
 night_store_cost_per_store_per_night_inr decimal(12,2) NOT NULL);
IF OBJECT_ID('dbo.fact_orders','U') IS NULL
CREATE TABLE dbo.fact_orders(
 order_id varchar(30) PRIMARY KEY,
 customer_id varchar(20) NOT NULL REFERENCES dbo.dim_customer(customer_id),
 store_id varchar(20) NOT NULL REFERENCES dbo.dim_store(store_id),
 rider_id varchar(20) NOT NULL REFERENCES dbo.dim_rider(rider_id),
 city varchar(30) NOT NULL,
 created_at_ist datetime2(0) NOT NULL,
 order_date date NOT NULL REFERENCES dbo.dim_date(order_date),
 [hour] int NOT NULL REFERENCES dbo.dim_rider_cost([hour]),
 hour_band varchar(5) NOT NULL CHECK(hour_band IN ('Day','Night')),
 week_number int NOT NULL CHECK(week_number BETWEEN 1 AND 16),
 is_post_launch bit NOT NULL,
 gmv decimal(14,2) NOT NULL CHECK(gmv>0),
 discount decimal(14,2) NOT NULL CHECK(discount>=0),
 delivery_fee decimal(14,2) NOT NULL CHECK(delivery_fee>=0),
 refund_amount decimal(14,2) NOT NULL CHECK(refund_amount>=0),
 net_gmv decimal(14,2) NOT NULL,
 promo_code varchar(80) NULL,
 promised_minutes int NOT NULL,
 delivered_minutes int NOT NULL,
 on_time bit NOT NULL,
 CHECK(net_gmv=gmv-refund_amount),
 CHECK(discount<=gmv)
);
IF OBJECT_ID('dbo.data_quality_audit','U') IS NULL
CREATE TABLE dbo.data_quality_audit(issue varchar(100) PRIMARY KEY, rows_affected int NOT NULL, fix varchar(300) NOT NULL);
GO
