-- =====================================================================
-- DATA QUALITY TESTS
-- Setiap query mengembalikan jumlah baris yang MELANGGAR aturan.
-- Lolos = 0. (Ide yang sama dengan `dbt test`.)
-- Format: -- name: <nama_tes>  lalu satu query.
-- =====================================================================

-- name: fact_sales_grain_unique
SELECT COUNT(*) FROM (
    SELECT order_id, line_number FROM core.fact_sales
    GROUP BY 1, 2 HAVING COUNT(*) > 1
);

-- name: fact_sales_fk_customer
SELECT COUNT(*) FROM core.fact_sales f
LEFT JOIN core.dim_customer c ON c.customer_sk = f.customer_sk
WHERE c.customer_sk IS NULL;

-- name: fact_sales_fk_product
SELECT COUNT(*) FROM core.fact_sales f
LEFT JOIN core.dim_product p ON p.product_sk = f.product_sk
WHERE p.product_sk IS NULL;

-- name: fact_sales_fk_date
SELECT COUNT(*) FROM core.fact_sales f
LEFT JOIN core.dim_date d ON d.date_key = f.date_key
WHERE d.date_key IS NULL;

-- name: dim_customer_one_current_row
SELECT COUNT(*) FROM (
    SELECT customer_id FROM core.dim_customer
    GROUP BY 1 HAVING SUM(CASE WHEN is_current THEN 1 ELSE 0 END) <> 1
);

-- name: dim_customer_no_overlapping_versions
SELECT COUNT(*) FROM core.dim_customer a
JOIN core.dim_customer b
  ON a.customer_id = b.customer_id AND a.customer_sk < b.customer_sk
 AND a.valid_from < b.valid_to AND b.valid_from < a.valid_to;

-- name: net_amount_not_negative
SELECT COUNT(*) FROM core.fact_sales WHERE net_amount < 0;

-- name: mart_reconciles_with_core
SELECT COUNT(*) FROM (
    SELECT (SELECT SUM(revenue)    FROM mart_sales.daily_sales_by_category)
         - (SELECT SUM(net_amount) FROM core.fact_sales) AS diff
) WHERE ABS(diff) > 0.01;
