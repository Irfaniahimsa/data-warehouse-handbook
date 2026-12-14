-- =====================================================================
-- LAYER 2: STAGING (silver)
-- Tujuan: membersihkan & menstandarkan data mentah TANPA mengubah grain.
-- Dibuat sebagai VIEW: murah, selalu up-to-date, tidak menyimpan data dua kali.
-- =====================================================================
CREATE SCHEMA IF NOT EXISTS staging;

-- Snowflake/Redshift/BigQuery punya INITCAP bawaan; DuckDB belum, jadi kita buat macro.
CREATE OR REPLACE MACRO initcap(s) AS
    array_to_string(list_transform(string_split(lower(s), ' '), lambda w: upper(w[1]) || w[2:]), ' ');

CREATE OR REPLACE VIEW staging.stg_customers AS
SELECT
    CAST(customer_id AS INTEGER)              AS customer_id,
    TRIM(customer_name)                       AS customer_name,
    INITCAP(TRIM(city))                       AS city,
    UPPER(TRIM(segment))                      AS segment,
    CAST(updated_at AS TIMESTAMP)             AS updated_at
FROM raw.customers
-- ambil versi terbaru per customer jika sumber mengirim duplikat
QUALIFY ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY updated_at DESC) = 1;

CREATE OR REPLACE VIEW staging.stg_products AS
SELECT
    CAST(product_id AS INTEGER)               AS product_id,
    TRIM(product_name)                        AS product_name,
    INITCAP(TRIM(category))                   AS category,
    CAST(list_price AS DECIMAL(12,2))         AS list_price
FROM raw.products;

CREATE OR REPLACE VIEW staging.stg_orders AS
SELECT
    CAST(order_id AS INTEGER)                 AS order_id,
    CAST(customer_id AS INTEGER)              AS customer_id,
    CAST(order_ts AS TIMESTAMP)               AS order_ts,
    LOWER(TRIM(status))                       AS status
FROM raw.orders
WHERE order_id IS NOT NULL;

CREATE OR REPLACE VIEW staging.stg_order_items AS
SELECT
    CAST(order_id AS INTEGER)                 AS order_id,
    CAST(line_number AS INTEGER)              AS line_number,
    CAST(product_id AS INTEGER)               AS product_id,
    CAST(quantity AS INTEGER)                 AS quantity,
    CAST(unit_price AS DECIMAL(12,2))         AS unit_price,
    CAST(discount AS DECIMAL(12,2))           AS discount
FROM raw.order_items
WHERE TRY_CAST(quantity AS INTEGER) > 0;   -- buang baris rusak/qty <= 0
