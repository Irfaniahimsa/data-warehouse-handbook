-- =====================================================================
-- LAYER 3: CORE / DIMENSIONAL MODEL (gold) — DIMENSI
-- =====================================================================
CREATE SCHEMA IF NOT EXISTS core;
CREATE SEQUENCE IF NOT EXISTS core.seq_customer_sk START 1;
CREATE SEQUENCE IF NOT EXISTS core.seq_product_sk  START 1;

-- ---------------------------------------------------------------------
-- dim_date: dibangkitkan sekali, bukan diambil dari sumber.
-- date_key berformat YYYYMMDD (integer) -> join cepat & mudah dibaca.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS core.dim_date AS
SELECT
    CAST(strftime(d, '%Y%m%d') AS INTEGER)    AS date_key,
    CAST(d AS DATE)                           AS full_date,
    EXTRACT(year FROM d)                      AS year,
    EXTRACT(quarter FROM d)                   AS quarter,
    EXTRACT(month FROM d)                     AS month,
    strftime(d, '%B')                         AS month_name,
    EXTRACT(isodow FROM d)                    AS day_of_week,
    EXTRACT(isodow FROM d) IN (6, 7)          AS is_weekend
FROM generate_series(DATE '2025-01-01', DATE '2026-12-31', INTERVAL 1 DAY) AS t(d);

-- ---------------------------------------------------------------------
-- dim_product: SCD Type 1 (overwrite). Riwayat harga/kategori tidak disimpan.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS core.dim_product (
    product_sk    INTEGER PRIMARY KEY,
    product_id    INTEGER NOT NULL UNIQUE,   -- natural / business key
    product_name  VARCHAR,
    category      VARCHAR,
    list_price    DECIMAL(12,2)
);

-- update baris yang sudah ada
UPDATE core.dim_product AS d
SET product_name = s.product_name,
    category     = s.category,
    list_price   = s.list_price
FROM staging.stg_products AS s
WHERE d.product_id = s.product_id
  AND (d.product_name IS DISTINCT FROM s.product_name
    OR d.category     IS DISTINCT FROM s.category
    OR d.list_price   IS DISTINCT FROM s.list_price);

-- insert produk baru
INSERT INTO core.dim_product
SELECT nextval('core.seq_product_sk'), s.product_id, s.product_name, s.category, s.list_price
FROM staging.stg_products s
WHERE NOT EXISTS (SELECT 1 FROM core.dim_product d WHERE d.product_id = s.product_id);

-- ---------------------------------------------------------------------
-- dim_customer: SCD Type 2 (simpan riwayat).
-- Jika city/segment berubah, baris lama "ditutup" dan versi baru dibuat.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS core.dim_customer (
    customer_sk    INTEGER PRIMARY KEY,
    customer_id    INTEGER NOT NULL,
    customer_name  VARCHAR,
    city           VARCHAR,
    segment        VARCHAR,
    valid_from     TIMESTAMP NOT NULL,
    valid_to       TIMESTAMP NOT NULL,      -- '9999-12-31' = masih berlaku
    is_current     BOOLEAN   NOT NULL
);

-- Langkah 1: tutup versi lama yang atribut terlacaknya berubah
UPDATE core.dim_customer AS d
SET valid_to   = s.updated_at,
    is_current = FALSE
FROM staging.stg_customers AS s
WHERE d.customer_id = s.customer_id
  AND d.is_current
  AND (d.city IS DISTINCT FROM s.city OR d.segment IS DISTINCT FROM s.segment);

-- Langkah 2: sisipkan versi baru (customer baru + customer yang barusan ditutup)
INSERT INTO core.dim_customer
SELECT
    nextval('core.seq_customer_sk'),
    s.customer_id, s.customer_name, s.city, s.segment,
    -- customer yang belum pernah ada: berlaku sejak "awal waktu"
    CASE WHEN EXISTS (SELECT 1 FROM core.dim_customer x WHERE x.customer_id = s.customer_id)
         THEN s.updated_at ELSE TIMESTAMP '1900-01-01' END,
    TIMESTAMP '9999-12-31',
    TRUE
FROM staging.stg_customers s
WHERE NOT EXISTS (
    SELECT 1 FROM core.dim_customer d
    WHERE d.customer_id = s.customer_id AND d.is_current
);
