# Membangun Data Warehouse E-Commerce: ELT, Physical Design, dan Data Mart

![Engine](https://img.shields.io/badge/Engine-DuckDB-FFF000?logo=duckdb&logoColor=black)
![Transform](https://img.shields.io/badge/Transform-SQL-336791?logo=postgresql&logoColor=white)
![Orchestration](https://img.shields.io/badge/Pipeline-Python-3776AB?logo=python&logoColor=white)

Toko online mencatat setiap pesanan, pembayaran, pembatalan, dan perubahan alamat pelanggan di database aplikasinya. Database tersebut dirancang untuk melayani transaksi satu per satu dengan cepat. Pertanyaan seperti "berapa pendapatan per kategori per kota selama tiga bulan terakhir" membutuhkan pemindaian jutaan baris sekaligus. Jika pertanyaan itu dijalankan langsung di database aplikasi, proses checkout pelanggan ikut melambat.

Artikel ini membahas pembangunan Data Warehouse untuk TokoKita, sebuah toko online fiktif yang menjual produk elektronik, fashion, perlengkapan rumah tangga, dan buku. Data sumbernya terdiri dari empat tabel: pelanggan, produk, pesanan, dan item pesanan. Data tersebut memiliki beberapa masalah yang umum ditemui di sistem operasional. Kolom status pesanan ditulis dengan format campuran seperti `completed`, `COMPLETED`, dan `" Completed "` dengan spasi. Nama kota tersimpan dalam huruf kecil. Ketika pelanggan pindah kota, data lamanya langsung ditimpa, sehingga laporan penjualan bulan sebelumnya ikut berpindah ke kota yang baru.

Data Warehouse TokoKita disiapkan untuk dua kebutuhan analisis. Tim penjualan memantau pendapatan, jumlah pesanan, dan nilai rata-rata pesanan per kategori dan kota. Tim pemasaran membutuhkan segmentasi pelanggan untuk program loyalitas. Seluruh kode SQL di artikel ini tersedia di folder [`demo/`](demo/) dan dapat dijalankan di komputer lokal menggunakan DuckDB.

---

## Daftar Isi

1. [Cloud Data Warehouse dan ETL/ELT](#1-cloud-data-warehouse-dan-etlelt)
2. [Physical Design dan Implementasi Data Warehouse](#2-physical-design-dan-implementasi-data-warehouse)
3. [Data Mart Development](#3-data-mart-development)
4. [Menjalankan Demo](#4-menjalankan-demo)
5. [Penutup](#penutup)
6. [Referensi](#referensi)

---

## 1. Cloud Data Warehouse dan ETL/ELT

Database operasional (OLTP) dan Data Warehouse (OLAP) memiliki tujuan yang berbeda. Database operasional menyimpan kondisi terkini dalam struktur ternormalisasi agar proses tulis cepat dan tidak terjadi duplikasi. Data Warehouse menyimpan riwayat dari banyak sumber dalam struktur dimensional agar proses baca dan agregasi lebih efisien.

| Aspek | Database Operasional (OLTP) | Data Warehouse (OLAP) |
|---|---|---|
| Pola Kueri | Membaca atau mengubah sedikit baris | Agregasi jutaan baris |
| Struktur Skema | Ternormalisasi (3NF) | Dimensional (*star schema*) |
| Format Penyimpanan | Per baris (*row-oriented*) | Umumnya per kolom (*column-oriented*) |
| Cakupan Waktu | Kondisi terkini | Riwayat bertahun-tahun |

### Pemisahan Storage dan Compute

Data Warehouse konvensional berjalan di server fisik dengan kapasitas penyimpanan dan komputasi yang terikat dalam satu mesin. Penambahan kapasitas komputasi berarti membeli server baru beserta penyimpanannya. Cloud Data Warehouse seperti Google BigQuery, Snowflake, dan Amazon Redshift memisahkan kedua komponen tersebut. Data disimpan satu kali di *object storage* dalam format kolumnar yang terkompresi, sedangkan komputasi dapat diperbesar, diperkecil, atau dimatikan sesuai beban kerja.

```mermaid
flowchart TB
    subgraph Compute["Compute Layer"]
        C1["Cluster Dashboard"]
        C2["Cluster Transformasi Malam"]
        C3["Cluster Analisis Ad-hoc"]
    end
    subgraph Storage["Storage Layer (kolumnar, terkompresi)"]
        S[("Satu salinan data")]
    end
    C1 --> S
    C2 --> S
    C3 --> S
```

Pemisahan ini memungkinkan proses transformasi malam hari berjalan di cluster besar selama beberapa menit lalu dimatikan, sementara dashboard siang hari memakai cluster kecil tersendiri tanpa saling berebut sumber daya. Format kolumnar juga membuat kueri `SUM(net_amount)` hanya membaca satu kolom, bukan seluruh isi baris.

| Platform | Model Komputasi | Pengaturan Data Fisik |
|---|---|---|
| Google BigQuery | *Serverless*, biaya per data yang dipindai atau kapasitas *slot* | *Partitioning* dan *clustering* (maksimal 4 kolom) |
| Snowflake | *Virtual warehouse* yang dapat diubah ukurannya dan dihentikan otomatis | *Micro-partition* otomatis, *clustering key* opsional |
| Amazon Redshift | Cluster *provisioned* atau Redshift Serverless | *Distribution style* dan *sort key* |
| Azure Synapse / Microsoft Fabric | *SQL pool* atau kapasitas Fabric | Distribusi *hash*, *round-robin*, *replicated* |
| Databricks SQL | *SQL warehouse* di atas Delta Lake | *Partitioning*, Z-order, *liquid clustering* |

### Pergeseran dari ETL ke ELT

Pola Extract, Transform, Load (ETL) membersihkan data di server terpisah sebelum data masuk ke Data Warehouse. Pola ini dikembangkan ketika kapasitas komputasi Data Warehouse masih mahal dan terbatas. Pada Cloud Data Warehouse, kapasitas komputasi dapat ditambah sesuai kebutuhan, sehingga pola Extract, Load, Transform (ELT) menjadi lebih umum. Data mentah dimuat terlebih dahulu, kemudian ditransformasi menggunakan SQL di dalam Data Warehouse.

```mermaid
flowchart LR
    subgraph ETL
        A1[(Sumber)] --> B1[Server ETL] --> C1[(Data Warehouse)]
    end
    subgraph ELT
        A2[(Sumber)] --> B2[(DW: raw)] -->|SQL / dbt| C2[(DW: model dimensional)]
    end
```

| Aspek Pembanding | ETL | ELT |
|---|---|---|
| Lokasi Transformasi | Server atau *tool* eksternal (Informatica, SSIS, Spark) | Di dalam Data Warehouse menggunakan SQL |
| Penyimpanan Data Mentah | Umumnya tidak disimpan di Data Warehouse | Tersimpan di lapisan *raw* |
| Perubahan Aturan Bisnis | Data perlu diekstrak ulang dari sumber | Cukup menjalankan ulang transformasi SQL |
| Risiko Utama | *Pipeline* eksternal menjadi kompleks | Biaya komputasi naik jika kueri tidak dioptimalkan |
| Kapan Digunakan | Data sensitif harus disamarkan sebelum masuk, volume mentah terlalu besar, atau transformasi tidak dapat ditulis dalam SQL | Volume data terus bertambah dan aturan bisnis sering berubah |

Dalam praktiknya, kedua pola sering dikombinasikan. *Tool* seperti Airbyte, Fivetran, atau Datastream memindahkan data apa adanya, penyamaran data sensitif dilakukan saat ingest, lalu transformasi utama dijalankan dengan SQL atau dbt di dalam Data Warehouse.

### Lapisan Data di Dalam Data Warehouse

Data Warehouse TokoKita dibagi menjadi empat skema berdasarkan tingkat kematangan data. Pembagian ini setara dengan *medallion architecture* (bronze, silver, gold) yang dipopulerkan Databricks dan struktur *staging* sampai *marts* pada dbt.

| Skema | Isi | Bentuk Fisik |
|---|---|---|
| `raw` | Salinan persis data sumber, seluruh kolom bertipe `VARCHAR`, ditambah kolom `_loaded_at` | Tabel, hanya ditambah (*append-only*) |
| `staging` | Data dengan tipe yang benar, teks seragam, dan duplikat dibuang | View |
| `core` | Tabel fakta dan dimensi (*star schema*) | Tabel |
| `mart_sales`, `mart_marketing` | Tabel ringkas untuk masing-masing tim | Tabel |

Seluruh kolom di skema `raw` sengaja bertipe `VARCHAR` agar perubahan format di sistem sumber tidak menggagalkan proses muat. Konversi tipe dan pembersihan dilakukan di skema `staging`:

```sql
CREATE OR REPLACE VIEW staging.stg_orders AS
SELECT
    CAST(order_id AS INTEGER)      AS order_id,
    CAST(customer_id AS INTEGER)   AS customer_id,
    CAST(order_ts AS TIMESTAMP)    AS order_ts,
    LOWER(TRIM(status))            AS status
FROM raw.orders
WHERE order_id IS NOT NULL;
```

Tabel `raw.customers` juga menyimpan setiap versi data pelanggan yang pernah dikirim sumber. View `stg_customers` mengambil versi terbaru per pelanggan dengan `QUALIFY ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY updated_at DESC) = 1`, sehingga riwayat tetap ada di `raw` tetapi lapisan berikutnya hanya menerima satu baris per pelanggan.

### Incremental Load

Tabel fakta yang terus bertambah tidak perlu diproses ulang dari awal setiap hari. *Incremental load* hanya memproses baris yang belum ada di tabel tujuan. Pada `fact_sales`, filter berikut melewati item pesanan yang sudah dimuat sebelumnya:

```sql
INSERT INTO core.fact_sales (...)
SELECT ...
FROM staging.stg_orders o
JOIN staging.stg_order_items i ON i.order_id = o.order_id
WHERE o.status <> 'cancelled'
  AND NOT EXISTS (
      SELECT 1 FROM core.fact_sales f
      WHERE f.order_id = o.order_id AND f.line_number = i.line_number
  );
```

Jika baris lama dapat berubah, misalnya status pesanan berganti dari `shipped` menjadi `completed`, pola yang digunakan adalah `MERGE`. Perintah ini tersedia di BigQuery, Snowflake, Redshift, dan Synapse:

```sql
MERGE INTO core.fact_orders AS t
USING (
    SELECT * FROM staging.stg_orders
    WHERE updated_at > (SELECT MAX(updated_at) FROM core.fact_orders)
) AS s
ON t.order_id = s.order_id
WHEN MATCHED THEN UPDATE SET status = s.status, updated_at = s.updated_at
WHEN NOT MATCHED THEN INSERT (order_id, status, updated_at)
                      VALUES (s.order_id, s.status, s.updated_at);
```

Pada dbt, logika yang sama ditulis dengan konfigurasi `materialized='incremental'` dan makro `is_incremental()`:

```sql
{{ config(materialized='incremental', unique_key='order_id') }}

select order_id, customer_id, status, updated_at
from {{ ref('stg_orders') }}
{% if is_incremental() %}
  where updated_at > (select max(updated_at) from {{ this }})
{% endif %}
```

Model *incremental* menyimpan status dari proses sebelumnya, sehingga rentan kehilangan sifat *idempotent* (hasil harus sama ketika dijalankan ulang). Data yang terlambat masuk (*late-arriving data*) dapat terlewat jika filter hanya memakai nilai `MAX(updated_at)`. Penanganan yang umum adalah memberi jendela mundur beberapa hari pada filter dan mengandalkan `unique_key` untuk menghapus duplikat.

---

## 2. Physical Design dan Implementasi Data Warehouse

Rancangan logis menentukan tabel fakta, tabel dimensi, *grain*, dan relasi antartabel. Rancangan logis belum menentukan cara tabel tersebut disimpan. Tahap *physical design* melengkapinya dengan keputusan tentang tipe data, kunci penghubung, partisi, urutan penyimpanan, distribusi antar-node, dan bentuk materialisasi. Dua Data Warehouse dengan *star schema* yang sama dapat memiliki waktu kueri dan biaya yang sangat berbeda karena keputusan fisik ini.

### Star Schema TokoKita

```mermaid
erDiagram
    FACT_SALES }o--|| DIM_DATE : "date_key"
    FACT_SALES }o--|| DIM_CUSTOMER : "customer_sk"
    FACT_SALES }o--|| DIM_PRODUCT : "product_sk"

    FACT_SALES {
        int order_id PK
        int line_number PK
        int date_key FK
        int customer_sk FK
        int product_sk FK
        string order_status
        int quantity
        decimal gross_amount
        decimal discount
        decimal net_amount
    }
    DIM_DATE {
        int date_key PK
        date full_date
        int year
        int month
        bool is_weekend
    }
    DIM_CUSTOMER {
        int customer_sk PK
        int customer_id
        string city
        string segment
        timestamp valid_from
        timestamp valid_to
        bool is_current
    }
    DIM_PRODUCT {
        int product_sk PK
        int product_id
        string product_name
        string category
        decimal list_price
    }
```

*Grain* tabel `fact_sales` adalah satu item dalam satu pesanan. *Grain* ini ditetapkan sebelum kolom lain ditentukan karena membatasi pertanyaan yang dapat dijawab. Jika *grain* ditetapkan per hari, analisis per produk tidak lagi dapat dilakukan. Kolom `order_status` disimpan langsung di tabel fakta sebagai *degenerate dimension* karena tidak memiliki atribut tambahan yang perlu tabel tersendiri.

Pada implementasi Data Warehouse TokoKita, terdapat enam keputusan fisik yang diterapkan.

### Surrogate Key dan Slowly Changing Dimension Type 2

Kolom `customer_id` dari aplikasi hanya dapat mewakili satu kondisi pelanggan. Ketika pelanggan nomor 3 pindah dari Surabaya ke Bali pada 1 Maret 2025, sistem sumber menimpa kolom `city`. Jika `dim_customer` mengikuti perilaku yang sama, seluruh penjualan pelanggan tersebut pada Januari dan Februari akan terbaca sebagai penjualan di Bali.

`dim_customer` karena itu memakai *surrogate key* (`customer_sk`) dan pola *Slowly Changing Dimension* (SCD) Type 2. Setiap perubahan kota atau segmen menutup baris lama dan menambahkan baris baru dengan rentang berlaku `valid_from` sampai `valid_to`.

| Tipe SCD | Perilaku | Penerapan di TokoKita |
|---|---|---|
| Type 1 | Nilai lama ditimpa | `dim_product`, untuk koreksi nama dan kategori produk |
| Type 2 | Baris lama ditutup, baris versi baru ditambahkan | `dim_customer`, untuk kolom `city` dan `segment` |
| Type 3 | Nilai sebelumnya disimpan di kolom tambahan | Tidak digunakan |

Proses SCD Type 2 dijalankan dalam dua langkah. Langkah pertama menutup versi lama yang atributnya berubah:

```sql
UPDATE core.dim_customer AS d
SET valid_to = s.updated_at, is_current = FALSE
FROM staging.stg_customers AS s
WHERE d.customer_id = s.customer_id
  AND d.is_current
  AND (d.city IS DISTINCT FROM s.city OR d.segment IS DISTINCT FROM s.segment);
```

Langkah kedua menambahkan baris baru untuk pelanggan yang belum memiliki versi aktif, dengan `valid_to` bernilai `9999-12-31` dan `is_current` bernilai `TRUE`.

### Point-in-Time Join pada Tabel Fakta

Satu pelanggan kini dapat memiliki lebih dari satu baris di `dim_customer`. Join antara pesanan dan dimensi pelanggan yang hanya memakai `customer_id` akan menggandakan setiap baris fakta sebanyak jumlah versi pelanggan tersebut. Pemuatan `fact_sales` karena itu memilih versi pelanggan yang berlaku pada saat pesanan dibuat:

```sql
JOIN core.dim_customer c
  ON  c.customer_id = o.customer_id
  AND o.order_ts >= c.valid_from
  AND o.order_ts <  c.valid_to
```

Hasil setelah pelanggan nomor 3 berpindah kota:

```text
customer_sk | customer_id | city     | valid_from | valid_to   | is_current
          3 |           3 | Surabaya | 1900-01-01 | 2025-03-01 | false
         51 |           3 | Bali     | 2025-03-01 | 9999-12-31 | true

bulan   | city     | lines | revenue
2025-01 | Surabaya |     4 |  6510000.00
2025-02 | Surabaya |    13 | 13160000.00
2025-03 | Bali     |     1 |   680000.00
```

Penjualan Januari dan Februari tetap tercatat di Surabaya, sedangkan penjualan Maret tercatat di Bali.

### Tipe Data dan Measure yang Dapat Dijumlahkan

Nilai uang (`gross_amount`, `discount`, `net_amount`) disimpan sebagai `DECIMAL(14,2)`. Tipe `FLOAT` tidak digunakan karena menghasilkan selisih pembulatan saat dijumlahkan dalam jumlah besar. `date_key` disimpan sebagai integer berformat `YYYYMMDD` agar join ke `dim_date` lebih ringan daripada join berbasis tanggal atau teks.

Tabel fakta hanya menyimpan *measure* yang dapat dijumlahkan di dimensi apa pun (*additive*), yaitu `quantity` dan `net_amount`. Nilai rata-rata pesanan (*average order value*) tidak disimpan di tabel fakta karena rasio tidak dapat dijumlahkan ulang. Nilai tersebut dihitung saat kueri di lapisan Data Mart.

### Partitioning dan Clustering

Data Warehouse kolumnar tidak bergantung pada indeks B-Tree seperti database operasional. Peran indeks digantikan oleh *partitioning* dan *clustering*, yang memungkinkan *engine* melewati blok data yang tidak relevan berdasarkan metadata nilai minimum dan maksimum.

*Partitioning* membagi tabel berdasarkan satu kolom, umumnya tanggal. Kueri yang memfilter kolom tersebut hanya membaca partisi yang sesuai (*partition pruning*). Pada BigQuery mode *on-demand*, biaya dihitung dari jumlah *byte* yang dipindai, sehingga partisi berpengaruh langsung pada tagihan. *Clustering* mengurutkan data di dalam setiap partisi berdasarkan kolom yang sering difilter atau di-join.

Jika `fact_sales` dipindahkan ke BigQuery, definisi tabelnya menjadi:

```sql
CREATE TABLE tokokita.fact_sales (
  order_id INT64, line_number INT64, order_date DATE,
  customer_sk INT64, product_sk INT64, net_amount NUMERIC
)
PARTITION BY order_date
CLUSTER BY customer_sk, product_sk
OPTIONS (require_partition_filter = TRUE);
```

Opsi `require_partition_filter` menolak kueri yang tidak menyertakan filter tanggal, sehingga pemindaian seluruh riwayat secara tidak sengaja dapat dicegah. Tabel dimensi seperti `dim_product` tidak perlu dipartisi karena ukurannya kecil. Pada Snowflake, data otomatis dibagi ke *micro-partition*, dan *clustering key* manual hanya disarankan untuk tabel berukuran multi-terabyte karena proses *reclustering* juga menimbulkan biaya.

### Distribution Style pada Data Warehouse MPP

Amazon Redshift dan Azure Synapse menyebarkan data ke banyak node (*Massively Parallel Processing*). Ketika dua tabel yang di-join tersimpan di node berbeda, data harus dipindahkan melalui jaringan saat kueri berjalan.

| Distribution Style (Redshift) | Cara Kerja | Penggunaan |
|---|---|---|
| `KEY` | Baris dengan nilai kolom yang sama disimpan di *slice* yang sama | Tabel fakta dan dimensi besar yang sering di-join pada kolom tersebut |
| `ALL` | Salinan penuh tabel disimpan di setiap node | Dimensi kecil yang jarang berubah |
| `EVEN` | Baris disebar merata secara *round-robin* | Tabel yang tidak terlibat join |
| `AUTO` | Redshift menentukan gaya distribusi berdasarkan ukuran tabel | Nilai bawaan |

```sql
CREATE TABLE fact_sales (
    order_id     BIGINT,
    order_date   DATE SORTKEY,
    customer_sk  BIGINT DISTKEY,
    product_sk   BIGINT,
    net_amount   DECIMAL(14,2)
);
CREATE TABLE dim_customer (customer_sk BIGINT DISTKEY, city VARCHAR(64));
CREATE TABLE dim_date (date_key INT, full_date DATE) DISTSTYLE ALL;
```

`fact_sales` dan `dim_customer` memakai `customer_sk` sebagai *distribution key* agar join keduanya terjadi di node yang sama. `dim_date` memakai `DISTSTYLE ALL` karena ukurannya kecil dan dibutuhkan oleh hampir semua kueri.

### Materialisasi dan Pengujian Data

| Lapisan | Bentuk | Alasan |
|---|---|---|
| `staging` | View | Ringan dan selalu mengikuti data `raw` terbaru |
| `core.dim_*` | Tabel | Dipakai berulang oleh tabel fakta dan Data Mart |
| `core.fact_sales` | Tabel *incremental* | Volume besar, hanya baris baru yang diproses |
| `mart_*` | Tabel | Dibaca berulang kali oleh dashboard |

Pada Snowflake, BigQuery, dan Redshift, *constraint* `PRIMARY KEY` dan `FOREIGN KEY` sebagian besar hanya bersifat informatif dan tidak menolak data yang melanggar. Kualitas data karena itu dijaga melalui pengujian yang dijalankan setelah setiap proses muat. Setiap pengujian ditulis sebagai kueri yang mengembalikan jumlah baris pelanggaran, dan pengujian dinyatakan lolos jika hasilnya 0:

```sql
-- name: dim_customer_one_current_row
SELECT COUNT(*) FROM (
    SELECT customer_id FROM core.dim_customer
    GROUP BY 1 HAVING SUM(CASE WHEN is_current THEN 1 ELSE 0 END) <> 1
);
```

| Pengujian | Masalah yang Dicegah |
|---|---|
| `fact_sales_grain_unique` | Duplikasi item pesanan |
| `fact_sales_fk_customer`, `_fk_product`, `_fk_date` | Baris fakta tanpa pasangan dimensi |
| `dim_customer_one_current_row` | Pelanggan dengan nol atau lebih dari satu versi aktif |
| `dim_customer_no_overlapping_versions` | Rentang SCD yang tumpang tindih dan menggandakan join |
| `net_amount_not_negative` | Diskon melebihi harga |
| `mart_reconciles_with_core` | Total pendapatan di Data Mart berbeda dari tabel fakta |

Di lingkungan produksi, urutan muat, transformasi, dan pengujian dijalankan oleh *orchestrator* seperti Apache Airflow:

```python
from airflow import DAG
from airflow.operators.bash import BashOperator
from datetime import datetime

with DAG("tokokita_daily", start_date=datetime(2025, 1, 1),
         schedule="0 2 * * *", catchup=False) as dag:
    ingest    = BashOperator(task_id="ingest",    bash_command="python ingest.py")
    transform = BashOperator(task_id="transform", bash_command="dbt run")
    test      = BashOperator(task_id="test",      bash_command="dbt test")
    ingest >> transform >> test
```

---

## 3. Data Mart Development

Tim penjualan dan tim pemasaran membutuhkan data yang berbeda dari tabel yang sama. Tim penjualan menganalisis pendapatan per kategori dan kota. Tim pemasaran memilih pelanggan untuk program loyalitas. Data Mart menyajikan subset Data Warehouse yang disusun khusus untuk kebutuhan satu tim, sehingga pengguna tidak perlu memahami seluruh tabel di skema `core` dan hak aksesnya dapat dibatasi per tim.

### Dependent dan Independent Data Mart

```mermaid
flowchart LR
    subgraph Dependent
        S1[(Sumber)] --> W[(Skema core)]
        W --> M1[mart_sales]
        W --> M2[mart_marketing]
    end
    subgraph Independent
        S2[(Sumber A)] --> N1[Mart Penjualan]
        S3[(Sumber B)] --> N2[Mart Pemasaran]
        S2 --> N2
    end
```

*Independent Data Mart* dibangun langsung dari sistem sumber. Pendekatan ini cepat diterapkan, tetapi setiap mart memiliki logika pembersihan dan definisi metrik sendiri, sehingga angka "pendapatan" di satu mart dapat berbeda dengan mart lain. *Dependent Data Mart* dibangun dari Data Warehouse inti yang sudah terintegrasi, sehingga seluruh mart memakai definisi yang sama.

Perbedaan ini berkaitan dengan dua pendekatan klasik. Bill Inmon menyarankan pembangunan *Enterprise Data Warehouse* ternormalisasi terlebih dahulu, lalu Data Mart diturunkan darinya. Ralph Kimball menyarankan pembangunan Data Mart dimensional per proses bisnis secara bertahap, dengan syarat seluruh mart memakai *conformed dimensions* yang dihubungkan melalui *bus architecture*. Data Warehouse TokoKita menerapkan *Dependent Data Mart* dengan *conformed dimensions* di skema `core`: `dim_date`, `dim_customer`, dan `dim_product` dipakai bersama oleh kedua mart.

### Enterprise Bus Matrix

*Bus matrix* memetakan proses bisnis (baris) terhadap dimensi yang digunakannya (kolom). Matriks ini menunjukkan dimensi mana yang harus disepakati sebelum Data Mart baru dibangun.

| Proses Bisnis | Date | Customer | Product | City | Promotion | Channel |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| Penjualan | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Profil Pelanggan | ✔ | ✔ | | ✔ | ✔ | ✔ |
| Retur Barang | ✔ | ✔ | ✔ | ✔ | | |
| Inventori Harian | ✔ | | ✔ | ✔ | | |
| Kampanye Iklan | ✔ | | ✔ | | ✔ | ✔ |

Dimensi Date, Customer, dan Product dipakai oleh hampir semua proses. Jika Data Mart Retur memakai definisi Product yang berbeda dari Data Mart Penjualan, tingkat retur per kategori tidak dapat dihitung dengan benar.

### Rancangan Data Mart TokoKita

| Data Mart | Sumber dari `core` | Grain | Fokus Analisis |
|---|---|---|---|
| `mart_sales.daily_sales_by_category` | `fact_sales`, `dim_date`, `dim_product`, `dim_customer` (versi historis) | Per hari, kategori, dan kota | Pendapatan, jumlah pesanan, unit terjual, nilai rata-rata pesanan |
| `mart_marketing.customer_rfm` | `fact_sales`, `dim_date`, `dim_customer` (versi terkini) | Per pelanggan | Segmentasi pelanggan berdasarkan RFM |

Kedua mart memakai kolom kota dari `dim_customer` dengan cara berbeda. `mart_sales` memakai kota yang berlaku pada saat transaksi karena tim penjualan menganalisis lokasi terjadinya penjualan. `mart_marketing` memakai kota terkini (`is_current = TRUE`) karena promosi dikirim ke alamat pelanggan saat ini.

```sql
CREATE OR REPLACE TABLE mart_sales.daily_sales_by_category AS
SELECT
    d.full_date, d.year, d.month,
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
```

`mart_marketing.customer_rfm` mengelompokkan pelanggan berdasarkan *frequency* (jumlah pesanan) dan *monetary* (total belanja). Batas kelompok tidak ditetapkan dengan angka tetap seperti "minimal tiga pesanan", karena batas tetap dapat menempatkan hampir semua pelanggan di kelompok yang sama ketika pola belanja berubah. Fungsi `NTILE(3)` membagi pelanggan menjadi tiga kelompok sama besar berdasarkan peringkatnya:

```sql
CASE
    WHEN NTILE(3) OVER (ORDER BY b.monetary  DESC) = 1
     AND NTILE(3) OVER (ORDER BY b.frequency DESC) = 1 THEN 'Champion'
    WHEN NTILE(3) OVER (ORDER BY b.monetary  DESC) = 1 THEN 'Big Spender'
    WHEN NTILE(3) OVER (ORDER BY b.frequency DESC) = 1 THEN 'Loyal'
    ELSE 'Regular'
END AS customer_label
```

```text
customer_label | customers | avg_monetary
Champion       |        12 |   37056250
Big Spender    |         5 |   35338400
Loyal          |         5 |   26326800
Regular        |        28 |   21855571
```

### Bentuk Fisik dan Hak Akses

Data Mart TokoKita disimpan sebagai skema terpisah di dalam Data Warehouse yang sama. Alternatif lainnya adalah *view* (untuk data yang harus selalu terbaru dengan volume kecil), *materialized view* (untuk agregasi yang dijalankan berulang dengan pola sama), *project* atau *database* terpisah (untuk isolasi biaya dan keamanan), atau *semantic layer* seperti LookML dan dbt Semantic Layer.

Pemisahan per skema memudahkan pembatasan akses. Pada Snowflake atau Redshift, analis penjualan hanya diberi akses ke `mart_sales`:

```sql
CREATE ROLE sales_analyst;
GRANT USAGE  ON SCHEMA mart_sales TO ROLE sales_analyst;
GRANT SELECT ON ALL TABLES IN SCHEMA mart_sales TO ROLE sales_analyst;
```

Role tersebut tidak memiliki akses ke skema `raw`, `staging`, maupun `core`.

### Arsitektur Lengkap

```mermaid
flowchart LR
    APP[(Database Aplikasi)] --> RAW
    ADS[API Iklan] --> RAW
    CSV[Spreadsheet Gudang] --> RAW
    subgraph DWH["Cloud Data Warehouse"]
        RAW[raw] --> STG[staging] --> CORE[core]
        CORE --> MS[mart_sales]
        CORE --> MM[mart_marketing]
    end
    MS --> DASH[Dashboard BI]
    MM --> CRM[CRM dan Kampanye]
```

---

## 4. Menjalankan Demo

Demo menggunakan DuckDB, database analitik kolumnar yang berjalan di komputer lokal tanpa server. Fitur yang khusus untuk platform *cloud* (partisi BigQuery, distribusi Redshift, dan hak akses) ditampilkan sebagai contoh SQL di artikel ini dan tidak dijalankan di demo.

```bash
git clone https://github.com/Irfaniahimsa/data-warehouse-handbook.git
cd data-warehouse-handbook/demo
pip install -r requirements.txt
python run_pipeline.py
```

Skrip `run_pipeline.py` menjalankan dua batch. Batch pertama memuat 50 pelanggan, 20 produk, dan 400 pesanan periode Januari sampai Februari 2025. Batch kedua memindahkan tiga pelanggan ke Bali dan menambahkan pesanan bulan Maret. Seluruh pengujian dijalankan setelah setiap batch.

```text
fact_sales: 969 baris setelah batch 1 -> 1334 setelah batch 2
```

Batch kedua hanya memproses 365 baris baru. Baris yang sudah dimuat pada batch pertama tidak diproses ulang.

```text
.
├── README.md
└── demo/
    ├── run_pipeline.py
    ├── requirements.txt
    └── sql/
        ├── 01_staging.sql
        ├── 02_dimensions.sql
        ├── 03_fact_sales.sql
        ├── 04_data_marts.sql
        └── 05_tests.sql
```

---

## Penutup

Data Warehouse TokoKita memisahkan data ke empat lapisan: `raw` untuk data mentah, `staging` untuk pembersihan, `core` untuk model dimensional, dan `mart_*` untuk kebutuhan tiap tim. Pola ELT menjaga data mentah tetap tersedia untuk diproses ulang. Rancangan fisik menangani masalah pada data sumber, seperti format status yang tidak seragam, perpindahan kota pelanggan melalui SCD Type 2 dan *point-in-time join*, serta biaya pemindaian melalui partisi dan *clustering*. Kedua Data Mart dibangun dari *conformed dimensions* yang sama, sehingga angka pendapatan di tim penjualan dan pemasaran berasal dari satu sumber.

---

## Referensi

1. Kimball, R., & Ross, M. (2013). *The Data Warehouse Toolkit: The Definitive Guide to Dimensional Modeling* (3rd ed.). John Wiley & Sons.
2. Inmon, W. H. (2005). *Building the Data Warehouse* (4th ed.). John Wiley & Sons.
3. Reis, J., & Housley, M. (2022). *Fundamentals of Data Engineering: Plan and Build Robust Data Systems*. O'Reilly Media.
4. Google Cloud. (n.d.). Introduction to partitioned tables. Diakses dari https://cloud.google.com/bigquery/docs/partitioned-tables
5. Google Cloud. (n.d.). Introduction to clustered tables. Diakses dari https://cloud.google.com/bigquery/docs/clustered-tables
6. Snowflake. (n.d.). Micro-partitions & Data Clustering. Diakses dari https://docs.snowflake.com/en/user-guide/tables-clustering-micropartitions
7. Snowflake. (n.d.). Clustering Keys & Clustered Tables. Diakses dari https://docs.snowflake.com/en/user-guide/tables-clustering-keys
8. Amazon Web Services. (n.d.). Distribution styles. Amazon Redshift Database Developer Guide. Diakses dari https://docs.aws.amazon.com/redshift/latest/dg/c_choosing_dist_sort.html
9. dbt Labs. (n.d.). Configure incremental models. Diakses dari https://docs.getdbt.com/docs/build/incremental-models
10. Databricks. (n.d.). What is the medallion lakehouse architecture? Diakses dari https://docs.databricks.com/aws/en/lakehouse/medallion
11. Kimball Group. (n.d.). Enterprise Data Warehouse Bus Matrix. Diakses dari https://www.kimballgroup.com/data-warehouse-business-intelligence-resources/kimball-techniques/dimensional-modeling-techniques/enterprise-data-warehouse-bus-matrix/
12. DuckDB. (n.d.). DuckDB Documentation. Diakses dari https://duckdb.org/docs/
