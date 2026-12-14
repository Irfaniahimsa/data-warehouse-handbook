"""
Mini Data Warehouse "TokoKita" — demo ELT end-to-end dengan DuckDB.

Alur:
  1. EXTRACT + LOAD  : data sintetis dimasukkan apa adanya ke schema `raw`
  2. TRANSFORM (SQL) : raw -> staging -> core (star schema) -> data marts
  3. TEST            : data quality checks
  4. Batch kedua     : ada pelanggan pindah kota + order baru, pipeline
                       dijalankan ulang untuk menunjukkan SCD Type 2 & incremental load

Jalankan:  python run_pipeline.py
"""
from __future__ import annotations

import random
import re
from datetime import datetime, timedelta
from pathlib import Path

import duckdb

BASE = Path(__file__).parent
SQL_DIR = BASE / "sql"
DB_PATH = BASE / "data" / "tokokita.duckdb"

CITIES = ["Jakarta", "Bandung", "Surabaya", "Yogyakarta", "Medan", "Makassar"]
SEGMENTS = ["retail", "reseller", "corporate"]
CATEGORIES = {
    "Elektronik": ["Earbuds", "Powerbank", "Keyboard", "Mouse", "Webcam"],
    "Fashion": ["Kaos Polos", "Jaket Denim", "Sneakers", "Topi", "Tas Ransel"],
    "Rumah Tangga": ["Rice Cooker", "Blender", "Dispenser", "Setrika", "Kipas Angin"],
    "Buku": ["Novel", "Buku SQL", "Komik", "Kamus", "Buku Resep"],
}

rng = random.Random(42)


# ---------------------------------------------------------------------------
# 1. EXTRACT + LOAD : simulasi data dari sistem OLTP masuk ke layer raw
# ---------------------------------------------------------------------------
def create_raw_tables(con: duckdb.DuckDBPyConnection) -> None:
    con.execute("CREATE SCHEMA IF NOT EXISTS raw")
    con.execute("""CREATE TABLE IF NOT EXISTS raw.customers(
        customer_id VARCHAR, customer_name VARCHAR, city VARCHAR,
        segment VARCHAR, updated_at VARCHAR, _loaded_at TIMESTAMP)""")
    con.execute("""CREATE TABLE IF NOT EXISTS raw.products(
        product_id VARCHAR, product_name VARCHAR, category VARCHAR,
        list_price VARCHAR, _loaded_at TIMESTAMP)""")
    con.execute("""CREATE TABLE IF NOT EXISTS raw.orders(
        order_id VARCHAR, customer_id VARCHAR, order_ts VARCHAR,
        status VARCHAR, _loaded_at TIMESTAMP)""")
    con.execute("""CREATE TABLE IF NOT EXISTS raw.order_items(
        order_id VARCHAR, line_number VARCHAR, product_id VARCHAR, quantity VARCHAR,
        unit_price VARCHAR, discount VARCHAR, _loaded_at TIMESTAMP)""")


def gen_orders(start_id: int, n: int, start: datetime, days: int, n_customers: int, prices: dict):
    orders, items = [], []
    for oid in range(start_id, start_id + n):
        ts = start + timedelta(days=rng.randrange(days), minutes=rng.randrange(1440))
        status = rng.choices(["completed", "shipped", "cancelled"], [80, 15, 5])[0]
        # sengaja dibuat "kotor": huruf besar/kecil tidak konsisten
        status = rng.choice([status, status.upper(), f" {status.title()} "])
        orders.append((str(oid), str(rng.randint(1, n_customers)), ts.isoformat(sep=" "), status))
        for line in range(1, rng.randint(1, 4) + 1):
            pid = rng.randint(1, len(prices))
            qty = rng.randint(1, 3)
            disc = rng.choice([0, 0, 0, 5000, 10000])
            items.append((str(oid), str(line), str(pid), str(qty), str(prices[pid]), str(disc)))
    return orders, items


def load_raw(con, table: str, rows: list[tuple]) -> None:
    if not rows:
        return
    placeholders = ", ".join(["?"] * (len(rows[0]) + 1))
    now = datetime.now()
    con.executemany(f"INSERT INTO raw.{table} VALUES ({placeholders})", [r + (now,) for r in rows])


def batch_1(con) -> None:
    customers = []
    for cid in range(1, 51):
        customers.append((str(cid), f"Pelanggan {cid:03d}", rng.choice(CITIES).lower(),
                          rng.choice(SEGMENTS), "2025-01-01 00:00:00"))
    products, prices, pid = [], {}, 1
    for cat, names in CATEGORIES.items():
        for name in names:
            price = rng.randrange(25, 900) * 1000
            products.append((str(pid), name, cat.lower(), str(price)))
            prices[pid] = price
            pid += 1
    orders, items = gen_orders(1, 400, datetime(2025, 1, 1), 59, 50, prices)
    load_raw(con, "customers", customers)
    load_raw(con, "products", products)
    load_raw(con, "orders", orders)
    load_raw(con, "order_items", items)
    con.execute("CREATE OR REPLACE TABLE raw._prices AS SELECT * FROM (VALUES " +
                ",".join(f"({k},{v})" for k, v in prices.items()) + ") t(pid, price)")


def batch_2(con) -> None:
    """Hari berikutnya: 3 pelanggan pindah kota, ada order bulan Maret."""
    moved = [(str(c), f"Pelanggan {c:03d}", "bali", "retail", "2025-03-01 00:00:00") for c in (3, 7, 11)]
    load_raw(con, "customers", moved)  # raw bersifat append-only, riwayat tidak dihapus
    prices = dict(con.execute("SELECT pid, price FROM raw._prices").fetchall())
    orders, items = gen_orders(401, 150, datetime(2025, 3, 1), 31, 50, prices)
    # pastikan pelanggan yang pindah punya order setelah pindah
    for i, c in enumerate((3, 7, 11)):
        oid = str(1000 + i)
        orders.append((oid, str(c), f"2025-03-{10 + i} 10:00:00", "completed"))
        items.append((oid, "1", "1", "1", str(prices[1]), "0"))
    load_raw(con, "orders", orders)
    load_raw(con, "order_items", items)


# ---------------------------------------------------------------------------
# 2. TRANSFORM : jalankan file SQL berurutan (konsep yang sama dengan dbt run)
# ---------------------------------------------------------------------------
def run_transformations(con) -> None:
    for f in ["01_staging.sql", "02_dimensions.sql", "03_fact_sales.sql", "04_data_marts.sql"]:
        con.execute((SQL_DIR / f).read_text())
        print(f"  [ok] {f}")


# ---------------------------------------------------------------------------
# 3. TEST
# ---------------------------------------------------------------------------
def run_tests(con) -> bool:
    text = (SQL_DIR / "05_tests.sql").read_text()
    blocks = re.findall(r"-- name: (\S+)\n(.*?;)", text, flags=re.S)
    ok = True
    for name, query in blocks:
        failures = con.execute(query).fetchall()[0][0]
        status = "PASS" if failures == 0 else f"FAIL ({failures})"
        ok &= failures == 0
        print(f"  {status:<10} {name}")
    return ok


def show(con, title: str, sql: str) -> None:
    print(f"\n--- {title} ---")
    print(con.sql(sql))


def main() -> None:
    DB_PATH.parent.mkdir(exist_ok=True)
    DB_PATH.unlink(missing_ok=True)
    con = duckdb.connect(str(DB_PATH))
    create_raw_tables(con)

    print("=== BATCH 1: initial load (Jan–Feb 2025) ===")
    batch_1(con)
    run_transformations(con)
    assert run_tests(con), "Data quality test gagal pada batch 1"
    rows_after_1 = con.execute("SELECT COUNT(*) FROM core.fact_sales").fetchall()[0][0]

    print("\n=== BATCH 2: incremental load (Mar 2025) + perubahan pelanggan ===")
    batch_2(con)
    run_transformations(con)
    assert run_tests(con), "Data quality test gagal pada batch 2"
    rows_after_2 = con.execute("SELECT COUNT(*) FROM core.fact_sales").fetchall()[0][0]
    print(f"\nfact_sales: {rows_after_1} baris setelah batch 1 -> {rows_after_2} setelah batch 2 "
          f"(+{rows_after_2 - rows_after_1} baris baru, baris lama tidak diproses ulang)")

    show(con, "SCD Type 2: riwayat pelanggan #3", """
        SELECT customer_sk, customer_id, city, valid_from, valid_to, is_current
        FROM core.dim_customer WHERE customer_id = 3 ORDER BY valid_from""")

    show(con, "Point-in-time: penjualan pelanggan #3 dicatat di kota yang benar", """
        SELECT strftime(d.full_date, '%Y-%m') AS bulan, c.city, COUNT(*) AS lines, SUM(f.net_amount) AS revenue
        FROM core.fact_sales f
        JOIN core.dim_customer c USING (customer_sk)
        JOIN core.dim_date d USING (date_key)
        WHERE c.customer_id = 3 GROUP BY ALL ORDER BY bulan""")

    show(con, "mart_sales: revenue per kategori per bulan", """
        SELECT year, month, category, SUM(total_orders) AS orders, SUM(revenue) AS revenue
        FROM mart_sales.daily_sales_by_category
        GROUP BY ALL ORDER BY year, month, revenue DESC""")

    show(con, "mart_marketing: distribusi label pelanggan", """
        SELECT customer_label, COUNT(*) AS customers, ROUND(AVG(monetary)) AS avg_monetary
        FROM mart_marketing.customer_rfm GROUP BY 1 ORDER BY avg_monetary DESC""")

    con.close()
    print(f"\nSelesai. Database tersimpan di {DB_PATH.relative_to(BASE)}")


if __name__ == "__main__":
    main()
