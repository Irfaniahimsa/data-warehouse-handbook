-- =====================================================================
-- LAYER 4: DATA MARTS (dependent data marts)
-- Dibangun DARI core (bukan dari sumber), sehingga semua mart memakai
-- dimensi yang sama (conformed) -> angka antar-departemen konsisten.
-- =====================================================================
CREATE SCHEMA IF NOT EXISTS mart_sales;
CREATE SCHEMA IF NOT EXISTS mart_marketing;

-- ---------------------------------------------------------------------
-- Mart untuk tim Sales: ringkasan harian per kategori & kota.
-- Dimaterialisasi sebagai TABLE karena dibaca dashboard berkali-kali sehari.
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE mart_sales.daily_sales_by_category AS
SELECT
    d.full_date,
    d.year,
    d.month,
    p.category,
    c.city,
    COUNT(DISTINCT f.order_id)      AS total_orders,
    SUM(f.quantity)                 AS units_sold,
    SUM(f.net_amount)               AS revenue,
    ROUND(SUM(f.net_amount) / COUNT(DISTINCT f.order_id), 2) AS avg_order_value
FROM core.fact_sales f
JOIN core.dim_date     d ON d.date_key    = f.date_key
JOIN core.dim_product  p ON p.product_sk  = f.product_sk
JOIN core.dim_customer c ON c.customer_sk = f.customer_sk
GROUP BY ALL;

-- ---------------------------------------------------------------------
-- Mart untuk tim Marketing: profil pelanggan (RFM sederhana).
-- Memakai atribut customer TERKINI (is_current) karena dipakai untuk targeting.
-- ---------------------------------------------------------------------
CREATE OR REPLACE TABLE mart_marketing.customer_rfm AS
WITH base AS (
    SELECT
        c.customer_id,
        MAX(d.full_date)            AS last_order_date,
        COUNT(DISTINCT f.order_id)  AS frequency,
        SUM(f.net_amount)           AS monetary
    FROM core.fact_sales f
    JOIN core.dim_customer c ON c.customer_sk = f.customer_sk
    JOIN core.dim_date     d ON d.date_key    = f.date_key
    GROUP BY c.customer_id
)
SELECT
    b.customer_id,
    cur.customer_name,
    cur.city,
    cur.segment,
    b.last_order_date,
    b.frequency,
    b.monetary,
    NTILE(3) OVER (ORDER BY b.monetary  DESC) AS monetary_tier,   -- 1 = paling bernilai
    NTILE(3) OVER (ORDER BY b.frequency DESC) AS frequency_tier,  -- 1 = paling sering belanja
    CASE
        WHEN NTILE(3) OVER (ORDER BY b.monetary DESC) = 1
         AND NTILE(3) OVER (ORDER BY b.frequency DESC) = 1 THEN 'Champion'
        WHEN NTILE(3) OVER (ORDER BY b.monetary DESC) = 1  THEN 'Big Spender'
        WHEN NTILE(3) OVER (ORDER BY b.frequency DESC) = 1 THEN 'Loyal'
        ELSE 'Regular'
    END AS customer_label
FROM base b
JOIN core.dim_customer cur ON cur.customer_id = b.customer_id AND cur.is_current;

-- ---------------------------------------------------------------------
-- Keamanan: tiap tim hanya melihat mart-nya sendiri.
-- (DuckDB tidak punya RBAC; di BigQuery/Snowflake/Redshift contohnya:)
--   GRANT USAGE  ON SCHEMA mart_sales TO ROLE sales_analyst;
--   GRANT SELECT ON ALL TABLES IN SCHEMA mart_sales TO ROLE sales_analyst;
-- ---------------------------------------------------------------------
