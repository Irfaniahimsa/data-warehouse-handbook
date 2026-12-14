# Demo: Mini Data Warehouse "TokoKita"

Pipeline ELT end-to-end yang berjalan di laptop dengan [DuckDB](https://duckdb.org). Tidak perlu server atau akun cloud.

```bash
pip install -r requirements.txt
python run_pipeline.py
```

| File | Isi |
|---|---|
| `run_pipeline.py` | Membuat data sintetis → load ke `raw` → menjalankan SQL berurutan → test. Dijalankan 2 batch untuk mendemonstrasikan incremental load & SCD Type 2 |
| `sql/01_staging.sql` | Pembersihan & casting tipe data (VIEW) |
| `sql/02_dimensions.sql` | `dim_date`, `dim_product` (SCD1), `dim_customer` (SCD2) |
| `sql/03_fact_sales.sql` | `fact_sales` grain order-line, incremental, point-in-time join |
| `sql/04_data_marts.sql` | `mart_sales.daily_sales_by_category`, `mart_marketing.customer_rfm` |
| `sql/05_tests.sql` | 8 data quality test (lolos = 0 baris pelanggaran) |

Database hasil tersimpan di `data/tokokita.duckdb`. Buka dengan `duckdb data/tokokita.duckdb` (CLI) atau DBeaver untuk eksplorasi.
