USE EcommerceAnalytics2026;
GO

-- =========================================================
-- 0. Drop existing Star Schema tables in dependency order
-- =========================================================
IF OBJECT_ID('dbo.fact_orders', 'U') IS NOT NULL DROP TABLE dbo.fact_orders;
IF OBJECT_ID('dbo.dim_customers', 'U') IS NOT NULL DROP TABLE dbo.dim_customers;
IF OBJECT_ID('dbo.dim_products', 'U') IS NOT NULL DROP TABLE dbo.dim_products;
IF OBJECT_ID('dbo.dim_date', 'U') IS NOT NULL DROP TABLE dbo.dim_date;
GO

-- =========================================================
-- 1. dim_customers (Grain: 1 row per customer_id — 8,000 rows)
-- =========================================================
SELECT
    c.customer_id,
    c.country,
    CAST(c.age AS INT) AS age,
    CASE
        WHEN CAST(c.age AS INT) < 25 THEN '18-24'
        WHEN CAST(c.age AS INT) < 35 THEN '25-34'
        WHEN CAST(c.age AS INT) < 45 THEN '35-44'
        WHEN CAST(c.age AS INT) < 55 THEN '45-54'
        ELSE '55+'
    END AS age_group,
    c.gender,
    c.membership_tier,
    TRY_CAST(c.registration_date AS DATE) AS registration_date,
    c.acquisition_channel,
    c.preferred_category,
    c.preferred_device,
    c.preferred_payment_method,
    CAST(c.total_orders AS INT) AS profile_total_orders,
    CAST(c.total_spend_usd AS DECIMAL(12, 2)) AS profile_total_spend_usd,
    CAST(c.avg_order_value_usd AS DECIMAL(10, 2)) AS profile_avg_order_value_usd,
    CAST(c.days_since_last_purchase AS INT) AS days_since_last_purchase,
    CASE
        WHEN CAST(c.days_since_last_purchase AS INT) <= 30  THEN 'Active (<=30d)'
        WHEN CAST(c.days_since_last_purchase AS INT) <= 90  THEN 'Warm (31-90d)'
        WHEN CAST(c.days_since_last_purchase AS INT) <= 180 THEN 'At-Risk (91-180d)'
        ELSE 'Dormant (>180d)'
    END AS recency_segment,
    CAST(c.reviews_given AS INT) AS reviews_given,
    CAST(c.avg_review_score AS DECIMAL(3, 1)) AS avg_review_score,
    CAST(c.returns_made AS INT) AS returns_made,
    CAST(c.wishlist_items AS INT) AS wishlist_items,
    CAST(c.newsletter_subscribed AS BIT) AS is_newsletter_subscribed,
    CAST(c.churned AS BIT) AS is_churned
INTO dbo.dim_customers
FROM dbo.stg_customers c
WHERE c.customer_id IS NOT NULL;

ALTER TABLE dbo.dim_customers
ALTER COLUMN customer_id VARCHAR(20) NOT NULL;

ALTER TABLE dbo.dim_customers
ADD CONSTRAINT PK_dim_customers PRIMARY KEY (customer_id);
GO

-- =========================================================
-- 2. dim_products (Grain: 1 row per product — 140 rows)
-- =========================================================
SELECT
    ROW_NUMBER() OVER (ORDER BY p.category, p.product_name) AS product_key,
    p.product_name,
    p.category,
    CAST(p.total_orders AS INT) AS summary_total_orders,
    CAST(p.total_revenue_usd AS DECIMAL(12, 2)) AS summary_total_revenue_usd,
    CAST(p.avg_price AS DECIMAL(10, 2)) AS summary_avg_price,
    CAST(p.avg_rating AS DECIMAL(4, 2)) AS summary_avg_rating,
    CAST(p.return_rate AS DECIMAL(6, 2)) AS summary_return_rate,
    CAST(p.avg_discount_pct AS DECIMAL(6, 2)) AS summary_avg_discount_pct,
    CAST(p.avg_delivery_days AS DECIMAL(6, 2)) AS summary_avg_delivery_days
INTO dbo.dim_products
FROM dbo.stg_product_summary p
WHERE p.product_name IS NOT NULL;

ALTER TABLE dbo.dim_products
ALTER COLUMN product_key INT NOT NULL;

ALTER TABLE dbo.dim_products
ADD CONSTRAINT PK_dim_products PRIMARY KEY (product_key);

CREATE UNIQUE INDEX UQ_dim_products_name ON dbo.dim_products (product_name);
GO

-- =========================================================
-- 3. dim_date (Grain: 1 row per calendar date, 2020–2026)
-- =========================================================
DECLARE @StartDate DATE = '2020-01-01';
DECLARE @EndDate   DATE = '2026-12-31';

;WITH DateSeries AS (
    SELECT @StartDate AS full_date
    UNION ALL
    SELECT DATEADD(DAY, 1, full_date)
    FROM DateSeries
    WHERE full_date < @EndDate
)
SELECT
    CAST(CONVERT(VARCHAR(8), full_date, 112) AS INT) AS date_key,
    full_date,
    YEAR(full_date) AS year,
    MONTH(full_date) AS month,
    DATENAME(MONTH, full_date) AS month_name,
    CONCAT('Q', DATEPART(QUARTER, full_date)) AS quarter,
    FORMAT(full_date, 'yyyy-MM') AS year_month,
    DATENAME(WEEKDAY, full_date) AS day_of_week,
    DATEPART(WEEKDAY, full_date) AS day_of_week_num,
    CASE WHEN DATENAME(WEEKDAY, full_date) IN ('Saturday', 'Sunday') THEN 1 ELSE 0 END AS is_weekend
INTO dbo.dim_date
FROM DateSeries
OPTION (MAXRECURSION 4000);

ALTER TABLE dbo.dim_date
ALTER COLUMN date_key INT NOT NULL;

ALTER TABLE dbo.dim_date
ADD CONSTRAINT PK_dim_date PRIMARY KEY (date_key);
GO

-- =========================================================
-- 4. fact_orders (Grain: 1 row per order_id — 25,000 rows)
-- =========================================================
SELECT
    o.order_id,
    o.customer_id,
    dp.product_key,
    CAST(CONVERT(VARCHAR(8), TRY_CAST(o.order_date AS DATE), 112) AS INT) AS order_date_key,
    TRY_CAST(o.order_date AS DATE) AS order_date,
    TRY_CAST(o.delivery_date AS DATE) AS delivery_date,
    o.order_status,
    CAST(o.returned AS BIT) AS is_returned,
    CAST(o.is_repeat_customer AS BIT) AS is_repeat_customer,
    o.payment_method,
    o.device_used,
    CAST(o.quantity AS INT) AS quantity,
    CAST(o.unit_price_usd AS DECIMAL(10, 2)) AS unit_price_usd,
    CAST(o.subtotal_usd AS DECIMAL(12, 2)) AS subtotal_usd,
    CAST(o.discount_pct AS INT) AS discount_pct,
    CAST(o.discount_amount_usd AS DECIMAL(10, 2)) AS discount_amount_usd,
    CAST(o.shipping_fee_usd AS DECIMAL(8, 2)) AS shipping_fee_usd,
    CAST(o.tax_pct AS INT) AS tax_pct,
    CAST(o.tax_amount_usd AS DECIMAL(10, 2)) AS tax_amount_usd,
    CAST(o.total_amount_usd AS DECIMAL(12, 2)) AS total_amount_usd,
    CAST(o.delivery_days AS INT) AS delivery_days,
    TRY_CAST(o.customer_rating AS DECIMAL(3, 1)) AS customer_rating,
    CAST(o.session_duration_minutes AS DECIMAL(6, 2)) AS session_duration_minutes,
    CAST(o.pages_viewed_before_purchase AS INT) AS pages_viewed_before_purchase
INTO dbo.fact_orders
FROM dbo.stg_orders o
INNER JOIN dbo.dim_products dp
    ON o.product_name = dp.product_name;

ALTER TABLE dbo.fact_orders
ALTER COLUMN order_id VARCHAR(20) NOT NULL;

ALTER TABLE dbo.fact_orders
ALTER COLUMN customer_id VARCHAR(20) NOT NULL;

ALTER TABLE dbo.fact_orders
ALTER COLUMN product_key INT NOT NULL;

ALTER TABLE dbo.fact_orders
ALTER COLUMN order_date_key INT NOT NULL;

ALTER TABLE dbo.fact_orders
ADD CONSTRAINT PK_fact_orders PRIMARY KEY (order_id);

ALTER TABLE dbo.fact_orders
ADD CONSTRAINT FK_fact_orders_customer FOREIGN KEY (customer_id)
    REFERENCES dbo.dim_customers (customer_id);

ALTER TABLE dbo.fact_orders
ADD CONSTRAINT FK_fact_orders_product FOREIGN KEY (product_key)
    REFERENCES dbo.dim_products (product_key);

ALTER TABLE dbo.fact_orders
ADD CONSTRAINT FK_fact_orders_order_date FOREIGN KEY (order_date_key)
    REFERENCES dbo.dim_date (date_key);
GO

-- =========================================================
-- 5. Verification Check
-- =========================================================
SELECT 'dim_customers' AS table_name, COUNT(*) AS row_count FROM dbo.dim_customers
UNION ALL
SELECT 'dim_products', COUNT(*) FROM dbo.dim_products
UNION ALL
SELECT 'dim_date', COUNT(*) FROM dbo.dim_date
UNION ALL
SELECT 'fact_orders', COUNT(*) FROM dbo.fact_orders;