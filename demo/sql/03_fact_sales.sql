-- =====================================================================
-- LAYER 3: CORE — TABEL FAKTA
-- Grain: SATU BARIS = SATU ITEM DALAM SATU ORDER (order line).
-- Dimuat secara INCREMENTAL: hanya order line yang belum ada di fakta.
-- =====================================================================
CREATE TABLE IF NOT EXISTS core.fact_sales (
    order_id       INTEGER NOT NULL,
    line_number    INTEGER NOT NULL,
    date_key       INTEGER NOT NULL,   -- FK -> dim_date
    customer_sk    INTEGER NOT NULL,   -- FK -> dim_customer (versi yang berlaku SAAT order)
    product_sk     INTEGER NOT NULL,   -- FK -> dim_product
    order_status   VARCHAR,            -- degenerate dimension
    quantity       INTEGER,
    gross_amount   DECIMAL(14,2),      -- quantity * unit_price
    discount       DECIMAL(14,2),
    net_amount     DECIMAL(14,2),      -- gross - discount  (additive measure)
    loaded_at      TIMESTAMP DEFAULT current_timestamp,
    PRIMARY KEY (order_id, line_number)
);

INSERT INTO core.fact_sales
    (order_id, line_number, date_key, customer_sk, product_sk, order_status,
     quantity, gross_amount, discount, net_amount)
SELECT
    o.order_id,
    i.line_number,
    CAST(strftime(o.order_ts, '%Y%m%d') AS INTEGER)        AS date_key,
    c.customer_sk,
    p.product_sk,
    o.status,
    i.quantity,
    i.quantity * i.unit_price                              AS gross_amount,
    i.discount,
    i.quantity * i.unit_price - i.discount                 AS net_amount
FROM staging.stg_orders o
JOIN staging.stg_order_items i ON i.order_id = o.order_id
-- point-in-time join: pilih versi customer yang berlaku saat order terjadi
JOIN core.dim_customer c
  ON  c.customer_id = o.customer_id
  AND o.order_ts >= c.valid_from
  AND o.order_ts <  c.valid_to
JOIN core.dim_product p ON p.product_id = i.product_id
WHERE o.status <> 'cancelled'
  -- incremental filter: lewati baris yang sudah dimuat
  AND NOT EXISTS (
      SELECT 1 FROM core.fact_sales f
      WHERE f.order_id = o.order_id AND f.line_number = i.line_number
  );
