# Catatan Belajar Data Warehouse: Cloud DWH, ELT, Physical Design, dan Data Mart

Ditulis oleh [Nama Kamu], [Program Studi, Universitas], Desember 2026.

Semester ini saya mengambil mata kuliah Data Warehouse. Tiga materi yang paling lama saya pahami adalah cloud data warehouse beserta ETL/ELT, physical design, dan data mart. Di kelas ketiganya dibahas terpisah per pertemuan. Saya baru benar-benar paham hubungan ketiganya setelah mencoba membangun warehouse kecil sendiri.

Tulisan ini adalah catatan dari proses itu. Contoh yang saya pakai adalah toko online fiktif bernama TokoKita. Semua kode SQL di artikel ini ada di folder [`demo/`](demo/) dan bisa dijalankan di laptop memakai DuckDB, tanpa akun cloud.

Isi:

1. [Kenapa perlu data warehouse](#1-kenapa-perlu-data-warehouse)
2. [Cloud data warehouse dan ETL/ELT](#2-cloud-data-warehouse-dan-etlelt)
3. [Physical design dan implementasi](#3-physical-design-dan-implementasi)
4. [Data mart](#4-data-mart)
5. [Menjalankan demo](#5-menjalankan-demo)
6. [Penutup](#6-penutup)
7. [Referensi](#7-referensi)

---

## 1. Kenapa perlu data warehouse

Misalnya TokoKita memakai PostgreSQL untuk aplikasinya. Setiap checkout, pembatalan, dan perubahan alamat tercatat di sana. Database seperti ini disebut OLTP. Desainnya ditujukan untuk banyak transaksi kecil yang cepat: ambil satu order, ubah satu status.

Masalah muncul ketika ada yang bertanya, "Revenue per kategori per kota tiga bulan terakhir berapa?" Query seperti itu harus memindai jutaan baris. Kalau dijalankan di database aplikasi, checkout pelanggan bisa ikut melambat. Data iklan dan data gudang juga tidak ada di database itu. Selain itu, database aplikasi hanya menyimpan kondisi terakhir. Kalau pelanggan pindah dari Surabaya ke Bali, kolom `city` langsung ditimpa. Laporan penjualan bulan lalu pun ikut berubah, seolah-olah semua transaksinya terjadi di Bali.

Data warehouse adalah database terpisah yang dibuat khusus untuk analisis. Isinya data dari banyak sumber, riwayatnya disimpan, dan strukturnya diatur supaya mudah di-query.

| | Database aplikasi (OLTP) | Data warehouse (OLAP) |
|---|---|---|
| Pola query | Ambil atau ubah sedikit baris | Agregasi jutaan baris |
| Skema | Ternormalisasi (3NF) | Dimensional (star schema) |
| Penyimpanan | Per baris | Umumnya per kolom |
| Riwayat | Kondisi terkini saja | Bertahun-tahun |

---

## 2. Cloud data warehouse dan ETL/ELT

### Apa bedanya dengan warehouse lama

Dulu perusahaan membeli server untuk warehouse dan menebak kapasitasnya untuk beberapa tahun ke depan. Storage dan compute ada di mesin yang sama. Kalau butuh compute lebih besar, storage ikut dibeli walaupun tidak perlu.

Di cloud data warehouse, storage dan compute dipisah. Data disimpan sekali di object storage dalam format kolumnar yang terkompresi. Compute bisa dinyalakan, diperbesar, atau dimatikan sesuai kebutuhan, dan beberapa cluster compute bisa membaca data yang sama.

```mermaid
flowchart TB
    subgraph Compute["Compute (bisa diperbesar atau dimatikan)"]
        C1["Cluster untuk dashboard"]
        C2["Cluster untuk job ELT malam"]
        C3["Cluster untuk data scientist"]
    end
    subgraph Storage["Storage (object storage, kolumnar)"]
        S[("Satu salinan data")]
    end
    C1 --> S
    C2 --> S
    C3 --> S
```

Dampaknya terasa dalam pekerjaan sehari-hari. Job transformasi malam hari bisa memakai cluster besar selama 20 menit lalu dimatikan, sementara dashboard siang hari memakai cluster kecil tersendiri. Keduanya tidak saling berebut resource. Penyimpanan kolumnar juga membuat `SUM(revenue)` cukup membaca satu kolom, bukan seluruh baris.

Platform yang dibahas di kelas dan yang saya baca dokumentasinya:

| Platform | Cara compute dibayar/diatur | Cara mengatur data secara fisik |
|---|---|---|
| Google BigQuery | Serverless, on-demand per data yang dipindai atau kapasitas slot | Partition + cluster (maks. 4 kolom) |
| Snowflake | Virtual warehouse yang bisa di-resize dan auto-suspend | Micro-partition otomatis, clustering key opsional |
| Amazon Redshift | Cluster provisioned atau Serverless | Distribution style + sort key |
| Azure Synapse / Fabric | SQL pool atau kapasitas Fabric | Distribusi hash, round-robin, replicated |
| Databricks SQL | SQL warehouse di atas Delta Lake | Partition, Z-order, liquid clustering |

Pilihan platform biasanya mengikuti cloud yang sudah dipakai perusahaan. Saya tidak menemukan alasan teknis yang membuat salah satunya selalu lebih unggul.

### ETL dan ELT

Langkahnya sama: extract dari sumber, transform, lalu load ke warehouse. Bedanya ada di tempat transformasi dijalankan.

```mermaid
flowchart LR
    subgraph ETL
        A1[(Sumber)] --> B1[Server ETL] --> C1[(Warehouse)]
    end
    subgraph ELT
        A2[(Sumber)] --> B2[(Warehouse: raw)] -->|SQL / dbt| C2[(Warehouse: model)]
    end
```

Pada ETL, data dibersihkan di server lain (Informatica, SSIS, Talend, Spark) sebelum masuk warehouse. Pola ini masuk akal di zaman compute warehouse masih mahal. Pada ELT, data mentah langsung dimuat, lalu diolah dengan SQL di dalam warehouse. Karena compute cloud warehouse mudah diperbesar, pekerjaan beratnya dipindah ke sana.

Keuntungan ELT yang baru saya sadari saat mengerjakan demo: data mentahnya tetap tersimpan. Waktu saya salah menulis logika pembersihan status order, saya cukup memperbaiki SQL lalu menjalankannya ulang. Saya tidak perlu menarik data dari sumber lagi.

| | ETL | ELT |
|---|---|---|
| Transformasi | Di luar warehouse | Di dalam warehouse |
| Data mentah di warehouse | Biasanya tidak ada | Ada |
| Kalau logika bisnis berubah | Extract ulang | Jalankan ulang SQL |
| Risiko | Pipeline di luar warehouse jadi rumit | Biaya compute naik kalau query asal-asalan |

ETL masih dipakai dalam beberapa kondisi. Contohnya kalau ada data sensitif seperti NIK yang harus di-mask sebelum masuk warehouse. Begitu juga log IoT berukuran terabyte yang cukup disimpan dalam bentuk agregat, atau transformasi yang tidak bisa ditulis dengan SQL. Dalam praktiknya banyak tim memakai campuran: tool seperti Airbyte atau Fivetran memindahkan data apa adanya, transformasi ringan dilakukan saat ingest, dan sisanya diolah dengan SQL atau dbt.

### Lapisan di dalam warehouse

Dalam pola ELT, data tidak ditaruh di satu schema saja. Databricks menyebut pembagiannya bronze, silver, dan gold (medallion architecture). Di dbt istilahnya staging, intermediate, dan marts. Di demo saya memakai empat schema:

- `raw`: salinan persis dari sumber. Semua kolom bertipe `VARCHAR` dan ada kolom `_loaded_at`. Isinya tidak pernah diubah, hanya ditambah.
- `staging`: tipe data dibetulkan, teks diseragamkan, duplikat dibuang. Bentuknya view.
- `core`: tabel fakta dan dimensi.
- `mart_sales` dan `mart_marketing`: tabel yang langsung dipakai tim.

Data mentah di demo sengaja saya buat berantakan. Status order bisa tertulis `completed`, `COMPLETED`, atau `" Completed "` dengan spasi. Staging yang merapikannya:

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

Untuk kota, awalnya saya memakai `INITCAP(city)` seperti di Snowflake. Ternyata DuckDB tidak punya fungsi itu, jadi saya membuat macro sendiri di `01_staging.sql`. Hal kecil seperti ini sering muncul ketika memindahkan SQL antar-platform.

### Incremental load

Setelah tabel fakta besar, memprosesnya ulang dari nol setiap hari jadi boros. Incremental load hanya memproses baris yang baru. Di demo, saya hanya memasukkan order line yang belum ada di tabel fakta:

```sql
INSERT INTO core.fact_sales (...)
SELECT ...
FROM staging.stg_orders o
JOIN staging.stg_order_items i ON i.order_id = o.order_id
WHERE NOT EXISTS (
    SELECT 1 FROM core.fact_sales f
    WHERE f.order_id = o.order_id AND f.line_number = i.line_number
);
```

Kalau baris lama bisa berubah (misalnya status order berganti dari `shipped` ke `completed`), yang dipakai adalah `MERGE`. Sintaks ini tersedia di BigQuery, Snowflake, Redshift, dan Synapse:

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

Di dbt, hal yang sama ditulis dengan `materialized='incremental'` dan macro `is_incremental()`:

```sql
{{ config(materialized='incremental', unique_key='order_id') }}

select order_id, customer_id, status, updated_at
from {{ ref('stg_orders') }}
{% if is_incremental() %}
  where updated_at > (select max(updated_at) from {{ this }})
{% endif %}
```

Dokumentasi dbt mengingatkan bahwa model incremental paling mudah merusak idempotency, yaitu sifat bahwa menjalankan ulang pipeline harus memberi hasil yang sama. Penyebab yang sering muncul adalah data yang datang terlambat dan duplikat dari sumber. Cara yang umum dipakai adalah memberi jendela mundur beberapa hari pada filter, lalu mengandalkan `unique_key` untuk membuang duplikat.

---

## 3. Physical design dan implementasi

Desain logis menentukan tabel apa saja yang ada dan bagaimana hubungannya. Desain fisik menentukan cara tabel itu disimpan: tipe data, partisi, urutan data, sebaran data di antara node, dan apakah tabel disimpan sebagai view atau table. Dua warehouse dengan star schema yang sama bisa berbeda jauh kecepatan dan biayanya karena keputusan fisik ini.

### Star schema di demo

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

Grain `fact_sales` adalah satu item dalam satu order. Grain ini saya tentukan sebelum menulis kolom apa pun, karena dari situlah ketahuan pertanyaan apa yang bisa dijawab. Kalau grain-nya per hari, kita tidak bisa lagi melihat penjualan per produk.

Dimensi customer memakai surrogate key (`customer_sk`), bukan `customer_id` dari aplikasi. Alasannya baru jelas di bagian SCD berikut.

### Menyimpan riwayat dengan SCD

Slowly Changing Dimension adalah cara menangani atribut dimensi yang berubah dari waktu ke waktu.

| Tipe | Perilaku | Contoh di demo |
|---|---|---|
| Type 1 | Nilai lama ditimpa | `dim_product`: kalau nama produk diperbaiki, yang lama tidak disimpan |
| Type 2 | Baris lama ditutup, baris versi baru ditambahkan | `dim_customer`: kota dan segmen |
| Type 3 | Nilai sebelumnya disimpan di kolom lain | Tidak dipakai |

Type 2 di demo dikerjakan dalam dua langkah. Pertama, versi lama yang kota atau segmennya berubah ditutup:

```sql
UPDATE core.dim_customer AS d
SET valid_to = s.updated_at, is_current = FALSE
FROM staging.stg_customers AS s
WHERE d.customer_id = s.customer_id
  AND d.is_current
  AND (d.city IS DISTINCT FROM s.city OR d.segment IS DISTINCT FROM s.segment);
```

Kedua, versi baru dimasukkan untuk customer yang belum punya baris aktif. Lalu saat mengisi tabel fakta, join ke dimensi customer harus mempertimbangkan tanggal order:

```sql
JOIN core.dim_customer c
  ON  c.customer_id = o.customer_id
  AND o.order_ts >= c.valid_from
  AND o.order_ts <  c.valid_to
```

Di batch kedua demo, pelanggan nomor 3 pindah dari Surabaya ke Bali per 1 Maret 2025. Isi tabelnya setelah pipeline dijalankan:

```text
customer_sk | customer_id | city     | valid_from | valid_to   | is_current
          3 |           3 | Surabaya | 1900-01-01 | 2025-03-01 | false
         51 |           3 | Bali     | 2025-03-01 | 9999-12-31 | true

bulan   | city     | lines | revenue
2025-01 | Surabaya |     4 |  6510000.00
2025-02 | Surabaya |    13 | 13160000.00
2025-03 | Bali     |     1 |   680000.00
```

Penjualan Januari dan Februari tetap tercatat di Surabaya. Kalau syarat tanggal di join tadi dihapus, setiap baris fakta milik pelanggan ini akan muncul dua kali karena cocok dengan dua versi customer. Kesalahan seperti ini tidak memunculkan error, hanya angka yang membengkak. Karena itu saya menambahkan test khusus untuk menangkapnya (dibahas di bawah).

### Keputusan fisik

**Partitioning.** Tabel dibagi berdasarkan satu kolom, biasanya tanggal. Kalau query memfilter kolom itu, engine hanya membaca partisi yang cocok. Di BigQuery mode on-demand, biaya dihitung dari data yang dipindai, jadi partisi langsung memengaruhi tagihan.

```sql
-- BigQuery
CREATE TABLE tokokita.fact_sales (
  order_id INT64, line_number INT64, order_date DATE,
  customer_sk INT64, product_sk INT64, net_amount NUMERIC
)
PARTITION BY order_date
CLUSTER BY customer_sk, product_sk
OPTIONS (require_partition_filter = TRUE);
```

Opsi `require_partition_filter` membuat BigQuery menolak query yang tidak memfilter tanggal. Saya merasa ini berguna untuk mencegah seseorang tanpa sengaja memindai seluruh riwayat. Partisi tidak perlu untuk tabel kecil seperti dimensi, dan partisi per jam untuk data yang sedikit justru menambah beban metadata.

**Clustering dan sort key.** Di dalam tiap partisi, data diurutkan berdasarkan kolom yang sering difilter atau di-join. Engine menyimpan nilai minimum dan maksimum tiap blok, sehingga blok yang pasti tidak relevan bisa dilewati. Di BigQuery urutan kolom clustering berpengaruh, dan maksimal empat kolom. Snowflake sudah membagi data ke micro-partition secara otomatis. Menurut dokumentasinya, clustering key manual baru disarankan untuk tabel yang sangat besar (ukuran terabyte), karena proses reclustering juga memakan biaya. Di Redshift padanannya adalah `SORTKEY`.

**Distribution.** Ini berlaku di warehouse MPP seperti Redshift dan Synapse, yang datanya disebar ke banyak node. Kalau dua tabel yang di-join berada di node berbeda, data harus dipindah lewat jaringan saat query berjalan.

| Redshift | Cara kerja | Cocok untuk |
|---|---|---|
| `KEY` | Baris dengan nilai kolom yang sama disimpan di slice yang sama | Fakta dan dimensi besar yang sering di-join lewat kolom itu |
| `ALL` | Salinan penuh tabel di setiap node | Dimensi kecil yang jarang berubah |
| `EVEN` | Disebar merata secara round-robin | Tabel yang tidak ikut join |
| `AUTO` | Redshift memilih sendiri sesuai ukuran tabel | Default |

```sql
-- Redshift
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

BigQuery dan Snowflake tidak meminta kita memilih distribusi. Meski begitu, data skew tetap bisa terjadi. Contohnya kalau semua transaksi guest memakai `customer_id = 0`: satu worker akan menanggung beban jauh lebih besar daripada yang lain.

**Tipe data.** Uang disimpan sebagai `DECIMAL`, bukan `FLOAT`, supaya tidak ada selisih pembulatan. Tanggal disimpan sebagai `DATE` atau `TIMESTAMP` karena partisi membutuhkannya. Key berupa integer lebih ringan untuk join daripada string. Pengecualiannya di layer raw: di sana saya justru memakai `VARCHAR` untuk semua kolom, supaya perubahan format di sumber tidak menggagalkan proses load.

**Constraint.** Di Snowflake, BigQuery, dan Redshift, `PRIMARY KEY` dan `FOREIGN KEY` sebagian besar hanya informasi untuk optimizer dan tidak dicek saat data dimasukkan. Jadi duplikat atau foreign key yatim tidak akan ditolak oleh database. Pengecekannya harus kita buat sendiri.

**Materialisasi.** Di demo, staging berbentuk view karena ringan dan selalu mengikuti data terbaru. Fakta dan dimensi berbentuk table, dan fakta diisi secara incremental. Mart juga berbentuk table karena dibaca berulang kali oleh dashboard. Materialized view bisa jadi pilihan untuk agregasi yang sering diakses, dengan catatan tidak semua jenis SQL didukung.

### Supaya bisa jalan tiap hari

Model yang bagus tetap perlu dijalankan secara rutin dan diawasi. Dari materi kuliah dan pengalaman membuat demo, ada beberapa hal yang menurut saya wajib:

- Environment `dev` dan `prod` dipisah, paling tidak berupa schema yang berbeda.
- Semua SQL disimpan di Git dan dijalankan sesuai urutan dependensi. Di demo, `run_pipeline.py` menjalankan file `01` sampai `04` secara berurutan. dbt melakukan hal yang sama secara otomatis.
- Ada test setelah setiap run.
- Ada penjadwal (Airflow, Dagster, atau scheduler bawaan platform) yang bisa mengirim notifikasi kalau ada langkah yang gagal.
- Hak akses dibatasi per role, dan kolom pribadi seperti email di-mask.

Test di demo saya tulis sebagai query yang mengembalikan jumlah baris yang melanggar aturan. Kalau hasilnya 0, test lolos.

```sql
-- name: dim_customer_one_current_row
SELECT COUNT(*) FROM (
    SELECT customer_id FROM core.dim_customer
    GROUP BY 1 HAVING SUM(CASE WHEN is_current THEN 1 ELSE 0 END) <> 1
);
```

Ada delapan test: keunikan grain fakta, tiga foreign key, satu baris aktif per customer, tidak ada periode SCD yang tumpang tindih, `net_amount` tidak negatif, dan total revenue di mart sama dengan total di tabel fakta. Test terakhir ini yang paling sering menangkap join yang salah.

Contoh DAG Airflow untuk menjalankan semuanya setiap jam 2 pagi:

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

## 4. Data mart

Data mart adalah bagian dari warehouse yang disiapkan untuk satu tim atau satu kebutuhan, misalnya sales, marketing, atau finance. Tim marketing tidak perlu mengenal semua tabel di `core`. Mereka cukup membuka satu tabel yang kolomnya sudah sesuai kebutuhan mereka, dan hak aksesnya bisa diatur per mart.

### Dependent atau independent

```mermaid
flowchart LR
    subgraph Dependent
        S1[(Sumber)] --> W[(Warehouse inti)]
        W --> M1[Mart Sales]
        W --> M2[Mart Marketing]
    end
    subgraph Independent
        S2[(Sumber A)] --> N1[Mart Sales]
        S3[(Sumber B)] --> N2[Mart Marketing]
        S2 --> N2
    end
```

Dependent data mart diambil dari warehouse inti. Independent data mart dibangun langsung dari sumber. Independent lebih cepat jadi, tapi setiap mart punya logika sendiri. Akibatnya, definisi "revenue" di mart Sales bisa berbeda dengan di mart Finance, dan rapat berujung pada perdebatan soal angka mana yang benar. Ada juga pendekatan hybrid yang mencampur keduanya.

Di kelas, perbedaan ini dibahas lewat dua tokoh. Inmon menyarankan membangun enterprise warehouse yang ternormalisasi lebih dulu, lalu menurunkan mart dari sana. Kimball menyarankan membangun mart dimensional per proses bisnis satu per satu, dengan syarat semuanya memakai dimensi yang sama (conformed dimension). Kumpulan mart itu terhubung lewat apa yang ia sebut bus architecture. Demo saya lebih dekat ke Kimball: `core` berisi conformed dimension, dan kedua mart diturunkan dari sana.

### Bus matrix

Alat perencanaan dari Kimball ini berupa tabel. Barisnya proses bisnis, kolomnya dimensi. Saya mencoba membuatnya untuk TokoKita:

| Proses bisnis | Date | Customer | Product | City | Promotion | Channel |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| Penjualan | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Profil pelanggan | ✔ | ✔ | | ✔ | ✔ | ✔ |
| Retur | ✔ | ✔ | ✔ | ✔ | | |
| Inventori harian | ✔ | | ✔ | ✔ | | |
| Kampanye iklan | ✔ | | ✔ | | ✔ | ✔ |

Dari tabel ini terlihat bahwa Date, Customer, dan Product dipakai hampir di semua proses. Ketiganya perlu disepakati definisinya sebelum mart mana pun dibuat. Kalau mart Retur punya versi "Product" sendiri, return rate per kategori tidak bisa dihitung dengan benar.

### Langkah membuat mart

Urutan yang saya pakai: tanya dulu ke pengguna keputusan apa yang mau mereka ambil, tentukan KPI-nya, tentukan grain mart, pilih fakta dan dimensi dari `core`, bangun tabelnya, cocokkan angkanya dengan `core`, lalu beri akses.

Untuk TokoKita saya mengandaikan dua tim. Tim sales ingin tahu kategori dan kota mana yang penjualannya naik. Tim marketing ingin tahu pelanggan mana yang layak masuk program loyalitas.

Mart sales memakai grain per hari, per kategori, per kota:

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

Kedua mart ternyata butuh kota pelanggan dengan cara yang berbeda. Mart sales memakai kota saat transaksi terjadi, yaitu versi historis dari SCD Type 2, karena mereka ingin tahu di mana penjualan terjadi. Mart marketing memakai kota terkini (`is_current = TRUE`), karena promo dikirim ke alamat pelanggan sekarang. Contoh ini yang akhirnya membuat saya paham kenapa satu tabel untuk semua tim tidak cukup.

Mart marketing memberi label sederhana berdasarkan RFM (recency, frequency, monetary). Di percobaan pertama saya memakai aturan "frekuensi minimal 3 order berarti Loyal". Ternyata hampir semua pelanggan di data sintetis saya belanja lebih dari 3 kali, sehingga hasilnya hanya dua label. Aturannya lalu saya ganti memakai `NTILE(3)`, yaitu membagi pelanggan menjadi tiga kelompok sama besar:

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

Akses diberikan per schema. Contoh di Snowflake atau Redshift:

```sql
CREATE ROLE sales_analyst;
GRANT USAGE  ON SCHEMA mart_sales TO ROLE sales_analyst;
GRANT SELECT ON ALL TABLES IN SCHEMA mart_sales TO ROLE sales_analyst;
```

Role ini tidak diberi akses ke `raw`, `staging`, maupun `core`.

Mart tidak harus berupa database terpisah. Bisa berupa schema seperti di demo, view, project terpisah (kalau biaya atau keamanannya perlu dipisah), atau semantic layer seperti LookML dan dbt Semantic Layer. Saya juga tidak akan membuat mart baru hanya untuk satu laporan sekali pakai, atau kalau isinya hampir sama dengan mart yang sudah ada. Kalau dimensi untuk subjek tersebut belum ada di `core`, lebih baik dimensinya dibuat dulu di sana.

### Gambaran lengkap

```mermaid
flowchart LR
    APP[(App DB)] --> RAW
    ADS[Google Ads API] --> RAW
    CSV[Spreadsheet gudang] --> RAW
    subgraph DWH["Cloud data warehouse"]
        RAW[raw] --> STG[staging] --> CORE[core]
        CORE --> MS[mart_sales]
        CORE --> MM[mart_marketing]
    end
    MS --> DASH[Dashboard]
    MM --> CRM[CRM / kampanye]
```

---

## 5. Menjalankan demo

```bash
git clone https://github.com/Irfaniahimsa/data-warehouse-handbook.git
cd data-warehouse-handbook/demo
pip install -r requirements.txt
python run_pipeline.py
```

Skrip ini menjalankan dua batch. Batch pertama memuat 50 pelanggan, 20 produk, dan 400 order periode Januari–Februari 2025. Batch kedua memindahkan tiga pelanggan ke Bali dan menambahkan order bulan Maret. Setelah setiap batch, kedelapan test dijalankan.

```text
fact_sales: 969 baris setelah batch 1 -> 1334 setelah batch 2
```

Hanya 365 baris baru yang diproses di batch kedua. Baris lama tidak disentuh lagi.

```text
demo/
├── run_pipeline.py
├── requirements.txt
└── sql/
    ├── 01_staging.sql
    ├── 02_dimensions.sql
    ├── 03_fact_sales.sql
    ├── 04_data_marts.sql
    └── 05_tests.sql
```

Saya memilih DuckDB karena gratis, ringan, dan sama-sama kolumnar seperti warehouse cloud. Konsekuensinya, partisi, distribusi, dan hak akses hanya bisa saya tunjukkan lewat contoh SQL untuk BigQuery, Snowflake, dan Redshift, tidak dijalankan langsung. Rencana berikutnya adalah memindahkan folder `sql/` ke dbt, lalu mencoba `fact_sales` di BigQuery sandbox untuk membandingkan jumlah data yang dipindai dengan dan tanpa partisi.

---

## 6. Penutup

Kalau saya membaca ulang catatan kuliah sekarang, ketiga materi ini ternyata saling berurutan. Cloud warehouse dan ELT menentukan di mana data disimpan dan bagaimana data masuk. Physical design menentukan seberapa cepat dan mahal data itu dibaca, dan test menjaga supaya isinya benar. Data mart menentukan bentuk data yang akhirnya dilihat pengguna.

Yang paling banyak mengajari saya justru kesalahan saat membuat demo: fungsi yang tidak ada di DuckDB, aturan RFM yang menghasilkan dua label saja, dan join SCD tanpa syarat tanggal yang menggandakan baris. Kalau ada yang menemukan kesalahan di tulisan atau kode ini, silakan buka issue di repo ini.

---

## 7. Referensi

1. Kimball, R., & Ross, M. (2013). *The Data Warehouse Toolkit: The Definitive Guide to Dimensional Modeling* (3rd ed.). Wiley.
2. Inmon, W. H. (2005). *Building the Data Warehouse* (4th ed.). Wiley.
3. Reis, J., & Housley, M. (2022). *Fundamentals of Data Engineering*. O'Reilly Media.
4. Google Cloud. Introduction to partitioned tables. https://cloud.google.com/bigquery/docs/partitioned-tables
5. Google Cloud. Introduction to clustered tables. https://cloud.google.com/bigquery/docs/clustered-tables
6. Snowflake. Micro-partitions & Data Clustering. https://docs.snowflake.com/en/user-guide/tables-clustering-micropartitions
7. Snowflake. Clustering Keys & Clustered Tables. https://docs.snowflake.com/en/user-guide/tables-clustering-keys
8. Amazon Web Services. Distribution styles, Amazon Redshift Database Developer Guide. https://docs.aws.amazon.com/redshift/latest/dg/c_choosing_dist_sort.html
9. dbt Labs. Configure incremental models. https://docs.getdbt.com/docs/build/incremental-models
10. dbt Labs. About incremental models. https://docs.getdbt.com/docs/build/incremental-models-overview
11. Databricks. What is the medallion lakehouse architecture? https://docs.databricks.com/aws/en/lakehouse/medallion
12. Kimball Group. Enterprise Data Warehouse Bus Matrix. https://www.kimballgroup.com/data-warehouse-business-intelligence-resources/kimball-techniques/dimensional-modeling-techniques/enterprise-data-warehouse-bus-matrix/
13. Kimball Group. Enterprise Data Warehouse Bus Architecture. https://www.kimballgroup.com/data-warehouse-business-intelligence-resources/kimball-techniques/dimensional-modeling-techniques/enterprise-data-warehouse-bus-architecture/
14. DuckDB Documentation. https://duckdb.org/docs/
15. [Nama Mata Kuliah], [Nama Dosen]. Materi Cloud Data Warehouse & ETL/ELT, Physical Design & Data Warehouse Implementation, dan Data Mart Development. [Universitas], 2026.

Seluruh data di demo adalah data sintetis, dan TokoKita adalah toko fiktif.
