# 🏗️ Dari Data Mentah ke Keputusan Bisnis
### Panduan praktis membangun Data Warehouse modern: Cloud DWH & ELT → Physical Design → Data Mart

![Topic](https://img.shields.io/badge/topic-Data%20Warehouse-blue)
![Level](https://img.shields.io/badge/level-beginner%20→%20intermediate-green)
![SQL](https://img.shields.io/badge/SQL-DuckDB%20%7C%20BigQuery%20%7C%20Snowflake%20%7C%20Redshift-orange)
![Demo](https://img.shields.io/badge/demo-runnable-success)

> **Penulis:** [Nama Kamu] · [Program Studi / Universitas] · Desember 2026
> **Waktu baca:** ± 25 menit · **Kode:** folder [`demo/`](demo/) bisa langsung dijalankan di laptop

---

## TL;DR

- **Cloud Data Warehouse** memisahkan *storage* dan *compute*, sehingga kita bisa menyimpan data sebanyak apa pun dengan murah dan hanya membayar tenaga komputasi saat dipakai. Inilah yang membuat pola **ELT** (load dulu, transform belakangan) jadi standar baru.
- **Physical design** adalah keputusan "di mana dan bagaimana data disimpan secara fisik" (partisi, clustering, distribusi, tipe data, materialisasi). Model logis yang bagus tetap bisa lambat dan mahal kalau desain fisiknya asal.
- **Data mart** adalah "etalase" data untuk satu departemen. Bangun mart **dari** warehouse inti yang memakai dimensi bersama (*conformed dimensions*), jangan langsung dari sistem sumber, supaya angka antartim tidak saling bertabrakan.
- Semua konsep di artikel ini saya praktikkan dalam **mini warehouse "TokoKita"** (DuckDB + SQL): staging, star schema, SCD Type 2, incremental load, dua data mart, dan 8 data quality test.

---

## Daftar Isi

0. [Kenapa Kita Butuh Data Warehouse?](#0-kenapa-kita-butuh-data-warehouse)
1. [Bagian 1 — Cloud Data Warehouse & ETL/ELT](#bagian-1--cloud-data-warehouse--etlelt)
2. [Bagian 2 — Physical Design & Implementasi Data Warehouse](#bagian-2--physical-design--implementasi-data-warehouse)
3. [Bagian 3 — Data Mart Development](#bagian-3--data-mart-development)
4. [Menyatukan Semuanya: Arsitektur End-to-End](#4-menyatukan-semuanya-arsitektur-end-to-end)
5. [Hands-on: Menjalankan Mini Warehouse TokoKita](#5-hands-on-menjalankan-mini-warehouse-tokokita)
6. [Kesalahan Umum yang Saya Temui](#6-kesalahan-umum-yang-saya-temui)
7. [Penutup](#7-penutup)
8. [Referensi](#8-referensi)

---

## 0. Kenapa Kita Butuh Data Warehouse?

Bayangkan sebuah e-commerce fiktif bernama **TokoKita**. Setiap detik ada orang yang checkout, membatalkan pesanan, atau mengganti alamat. Semua itu tercatat di database aplikasi (biasanya PostgreSQL/MySQL), sebuah sistem **OLTP** (*Online Transaction Processing*).

Lalu suatu pagi, manajer bertanya:

> *"Berapa revenue per kategori per kota selama 3 bulan terakhir, dan pelanggan mana yang paling loyal?"*

Kalau query ini dijalankan langsung di database aplikasi, ada tiga masalah:

1. **Mengganggu transaksi.** Query analitik memindai jutaan baris; checkout pelanggan bisa ikut melambat.
2. **Datanya tersebar.** Data order ada di aplikasi, data iklan di Google Ads, data gudang di spreadsheet.
3. **Tidak ada riwayat.** Database aplikasi menyimpan *kondisi sekarang*. Kalau pelanggan pindah dari Surabaya ke Bali, kota lamanya tertimpa, sehingga laporan penjualan bulan lalu ikut "pindah" ke Bali.

Data warehouse menyelesaikan tiga masalah itu: sebuah database **terpisah**, **terintegrasi**, **menyimpan riwayat**, dan **dioptimalkan untuk membaca & menganalisis**, bukan untuk menulis transaksi.

| Aspek | OLTP (database aplikasi) | OLAP (data warehouse) |
|---|---|---|
| Tujuan | Menjalankan bisnis (insert/update cepat) | Menganalisis bisnis (scan & agregasi besar) |
| Pola query | Ambil/ubah 1 baris (`WHERE id = 123`) | Agregasi jutaan baris (`GROUP BY bulan, kota`) |
| Desain skema | Ternormalisasi (3NF), menghindari duplikasi | Dimensional (star schema), mudah di-query |
| Penyimpanan | Row-oriented | Umumnya **column-oriented** |
| Data | Kondisi terkini | Historis, bertahun-tahun |
| Pengguna | Aplikasi | Analyst, BI dashboard, data scientist, model ML |

Sekarang, bagaimana membangunnya di era cloud?

---

## Bagian 1 — Cloud Data Warehouse & ETL/ELT

### 1.1 Apa yang Berubah Saat Data Warehouse Pindah ke Cloud?

Dulu, membangun data warehouse berarti membeli server (atau *appliance*) yang ukurannya ditebak untuk kebutuhan 3–5 tahun ke depan. Kalau tebakan terlalu kecil, sistem lambat; kalau terlalu besar, uang terbuang. Storage dan compute "terkunci" di mesin yang sama.

Cloud data warehouse mengubah permainan dengan **memisahkan storage dan compute**:

```mermaid
flowchart TB
    subgraph Users["Pengguna"]
        BI["Dashboard BI"]
        DA["Data Analyst"]
        ML["Data Scientist / ML"]
    end

    subgraph Compute["Compute Layer — bisa diperbesar/dimatikan kapan saja"]
        C1["Cluster / Warehouse A<br/>untuk dashboard"]
        C2["Cluster / Warehouse B<br/>untuk ELT malam hari"]
        C3["Cluster / Warehouse C<br/>untuk eksperimen ML"]
    end

    subgraph Storage["Storage Layer — object storage, columnar, terkompresi"]
        S[("Satu salinan data<br/>untuk semua")]
    end

    BI --> C1
    DA --> C1
    ML --> C3
    C1 --> S
    C2 --> S
    C3 --> S
```

Apa artinya dalam praktik?

- **Elastis.** Job ELT malam hari bisa memakai compute besar selama 20 menit, lalu dimatikan. Dashboard siang hari memakai compute kecil yang terpisah, sehingga keduanya tidak saling berebut resource.
- **Bayar sesuai pakai.** Data disimpan di object storage yang murah; biaya terbesar muncul hanya saat query berjalan.
- **Columnar storage + kompresi.** Query `SELECT SUM(revenue)` hanya membaca kolom `revenue`, bukan seluruh baris. Ini sebabnya warehouse bisa memindai miliaran baris dalam hitungan detik.
- **MPP (Massively Parallel Processing).** Satu query dipecah ke banyak node yang bekerja paralel.
- **Managed service.** Backup, patching, high availability, dan scaling diurus vendor. Tim data bisa fokus ke modelling.

### 1.2 Peta Pemain Cloud Data Warehouse

| Platform | Model compute | Cara "mengatur" data fisik | Cocok untuk |
|---|---|---|---|
| **Google BigQuery** | Serverless; bayar per data yang dipindai (on-demand) atau kapasitas slot | Partitioning (tanggal/integer) + clustering hingga 4 kolom | Tim yang tidak mau mengelola infrastruktur sama sekali, ekosistem GCP |
| **Snowflake** | *Virtual warehouse* (cluster compute) yang bisa di-resize & auto-suspend; multi-cloud | Micro-partition otomatis; clustering key opsional untuk tabel sangat besar | Multi-cloud, banyak tim dengan beban kerja berbeda, data sharing |
| **Amazon Redshift** | Cluster provisioned (RA3) atau Redshift Serverless | Distribution style (AUTO/EVEN/KEY/ALL) + sort key | Ekosistem AWS, kontrol tuning lebih detail |
| **Azure Synapse / Microsoft Fabric Warehouse** | Dedicated/serverless SQL pool; Fabric berbasis kapasitas | Distribusi hash/round-robin/replicated | Ekosistem Microsoft & Power BI |
| **Databricks SQL (Lakehouse)** | SQL warehouse di atas Delta Lake | Partitioning, Z-order / liquid clustering | Tim yang menggabungkan data engineering, ML, dan BI dalam satu platform |

> [!NOTE]
> Tidak ada "yang terbaik". Pemilihan biasanya ditentukan oleh cloud yang sudah dipakai perusahaan, pola biaya yang diinginkan (per-query vs per-jam), dan seberapa banyak kontrol tuning yang dibutuhkan tim.

### 1.3 ETL vs ELT: Bukan Sekadar Urutan Huruf

Kedua pola punya tiga langkah yang sama: **Extract** (ambil dari sumber), **Transform** (bersihkan, gabungkan, hitung), dan **Load** (masukkan ke warehouse). Bedanya ada di **di mana transformasi terjadi**.

```mermaid
flowchart LR
    subgraph ETL["ETL — Transform sebelum Load"]
        direction LR
        A1[(Sumber)] --> B1["Server ETL<br/>Informatica, SSIS, Talend, Spark"]
        B1 -->|"data sudah bersih"| C1[(Warehouse)]
    end
```

```mermaid
flowchart LR
    subgraph ELT["ELT — Load dulu, Transform di dalam warehouse"]
        direction LR
        A2[(Sumber)] -->|"apa adanya"| B2[(Warehouse: raw)]
        B2 -->|"SQL / dbt"| C2[(Warehouse: model bersih)]
    end
```

**Kenapa ELT jadi populer?** Karena asumsi lamanya sudah berubah. ETL lahir di masa ketika compute warehouse mahal dan terbatas, sehingga data harus "dirapikan" di server lain sebelum masuk. Di cloud, warehouse adalah mesin komputasi paling kuat yang kita punya, jadi lebih masuk akal membawa data mentah ke sana lalu mentransformasinya dengan SQL.

Keuntungan tambahan ELT yang sering terlupakan: **data mentah tetap tersimpan**. Kalau logika bisnis berubah (misalnya definisi "pelanggan aktif" diganti), kita cukup menjalankan ulang transformasi; tidak perlu menarik ulang data dari sumber.

| Pertanyaan | ETL | ELT |
|---|---|---|
| Di mana transformasi berjalan? | Server/engine terpisah | Di dalam warehouse (SQL) |
| Data mentah disimpan di warehouse? | Biasanya tidak | Ya (layer *raw*) |
| Skill utama | Tool ETL khusus, Java/Python | SQL (+ dbt, versi kontrol, testing) |
| Fleksibilitas mengubah logika | Rendah (harus extract ulang) | Tinggi (re-run transformasi) |
| Waktu sampai data tersedia | Lebih lambat (tunggu transform) | Cepat (load dulu) |
| Risiko | Pipeline kompleks di luar warehouse | Biaya compute membengkak, "data swamp" jika tidak dikelola |

#### Kapan ETL masih jadi pilihan yang tepat?

ELT bukan jawaban untuk semua kasus. ETL (atau setidaknya *transform* sebagian sebelum load) masih masuk akal ketika:

- **Data sensitif tidak boleh mendarat mentah.** Misalnya NIK atau nomor rekening harus di-*mask*/di-*hash* sebelum masuk warehouse karena regulasi.
- **Data sangat besar tapi hanya sebagian kecil yang berguna.** Log IoT berukuran terabyte per hari yang cukup diagregasi per menit.
- **Transformasi berat non-SQL.** Parsing gambar, NLP, atau logika kompleks yang lebih cocok di Spark/Python.
- **Warehouse on-premise lama** dengan compute terbatas.

Dalam praktik modern, yang sering terjadi adalah **hybrid**: tool EL (Fivetran, Airbyte, Datastream, AWS DMS) memindahkan data apa adanya, sedikit transformasi ringan dilakukan saat ingest (misalnya masking), dan sisanya dikerjakan dengan SQL/dbt di dalam warehouse.

### 1.4 Layer di Dalam Warehouse: Raw → Staging → Core → Mart

ELT bukan berarti "semua tabel ditumpuk di satu schema". Pola yang umum adalah memisahkan data berdasarkan tingkat kematangannya. Databricks mempopulerkan istilah **medallion architecture** (bronze → silver → gold); di komunitas dbt lebih dikenal sebagai **staging → intermediate → marts**. Idenya sama:

| Layer | Isi | Aturan main | Di demo TokoKita |
|---|---|---|---|
| **Raw / Bronze** | Salinan persis dari sumber + metadata `_loaded_at` | Append-only, jangan diubah | `raw.orders`, `raw.customers` (semua kolom `VARCHAR`) |
| **Staging / Silver** | Data dibersihkan: tipe data benar, nama seragam, duplikat dibuang | Grain sama dengan sumber, 1 sumber = 1 model | `staging.stg_orders`, dll. (VIEW) |
| **Core / Gold** | Model dimensional: fakta & dimensi terintegrasi | *Single source of truth* | `core.fact_sales`, `core.dim_customer` |
| **Mart** | Tabel siap pakai untuk satu tim/use case | Dibangun dari core, bukan dari raw | `mart_sales.*`, `mart_marketing.*` |

Contoh transformasi di layer staging dari demo: data mentah datang "kotor" (status `' Completed '`, `'SHIPPED'`, kota huruf kecil), lalu distandarkan:

```sql
-- demo/sql/01_staging.sql
CREATE OR REPLACE VIEW staging.stg_orders AS
SELECT
    CAST(order_id AS INTEGER)      AS order_id,
    CAST(customer_id AS INTEGER)   AS customer_id,
    CAST(order_ts AS TIMESTAMP)    AS order_ts,
    LOWER(TRIM(status))            AS status      -- ' Completed ' -> 'completed'
FROM raw.orders
WHERE order_id IS NOT NULL;
```

### 1.5 Incremental Load: Jangan Proses Ulang Semua Data Setiap Hari

Kalau tabel fakta punya 2 miliar baris dan setiap hari hanya bertambah 3 juta, memproses ulang semuanya setiap malam adalah pemborosan. Solusinya adalah **incremental load**: hanya proses baris yang baru atau berubah sejak run terakhir.

Ada dua pola yang paling umum:

**a) Append baris baru** (cocok untuk data event yang tidak pernah berubah):

```sql
-- demo/sql/03_fact_sales.sql (disederhanakan)
INSERT INTO core.fact_sales (...)
SELECT ...
FROM staging.stg_orders o
JOIN staging.stg_order_items i ON i.order_id = o.order_id
WHERE NOT EXISTS (                      -- lewati yang sudah dimuat
    SELECT 1 FROM core.fact_sales f
    WHERE f.order_id = o.order_id AND f.line_number = i.line_number
);
```

**b) Upsert dengan `MERGE`** (cocok jika baris lama bisa berubah, misalnya status order). Sintaks ini didukung BigQuery, Snowflake, Redshift, dan Synapse:

```sql
MERGE INTO core.fact_orders AS t
USING (
    SELECT * FROM staging.stg_orders
    WHERE updated_at > (SELECT MAX(updated_at) FROM core.fact_orders)  -- watermark
) AS s
ON t.order_id = s.order_id
WHEN MATCHED THEN UPDATE SET status = s.status, updated_at = s.updated_at
WHEN NOT MATCHED THEN INSERT (order_id, status, updated_at)
                      VALUES (s.order_id, s.status, s.updated_at);
```

Di dbt, pola yang sama ditulis lebih ringkas dengan materialization `incremental`, `unique_key`, dan macro `is_incremental()`:

```sql
-- models/core/fact_orders.sql (dbt)
{{ config(materialized='incremental', unique_key='order_id') }}

select order_id, customer_id, status, updated_at
from {{ ref('stg_orders') }}
{% if is_incremental() %}
  where updated_at > (select max(updated_at) from {{ this }})
{% endif %}
```

> [!WARNING]
> Incremental model bersifat *stateful*, jadi paling mudah merusak **idempotency** (menjalankan ulang harus memberi hasil yang sama). Hal yang perlu diwaspadai: data yang datang terlambat (*late-arriving data*), duplikat di sumber, dan zona waktu pada kolom watermark. Trik umum: beri jendela mundur, misalnya `>= max(updated_at) - interval 3 day`, lalu andalkan `unique_key` untuk deduplikasi.

---

## Bagian 2 — Physical Design & Implementasi Data Warehouse

### 2.1 Logical vs Physical Design: Analogi Rumah

- **Desain logis** = denah rumah. Ada ruang tamu, dua kamar, dapur, dan hubungan antarruangan. Di data warehouse: tabel fakta apa, dimensi apa, grain-nya apa, relasinya bagaimana.
- **Desain fisik** = spesifikasi bangunan. Pondasinya apa, pipa lewat mana, bahan lantainya apa. Di data warehouse: tipe data, partisi, clustering, distribusi antar-node, indeks, apakah disimpan sebagai *table*, *view*, atau *materialized view*.

Dua rumah dengan denah yang sama bisa punya biaya perawatan sangat berbeda. Begitu juga dua warehouse dengan star schema identik: yang satu query-nya 2 detik dan murah, yang lain 2 menit dan tagihannya membengkak.

### 2.2 Fondasi Logis: Star Schema TokoKita

Sebelum bicara fisik, kita butuh model logis yang jelas. Berikut star schema yang saya implementasikan di demo:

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
        string order_status "degenerate dimension"
        int quantity
        decimal gross_amount
        decimal discount
        decimal net_amount
    }
    DIM_DATE {
        int date_key PK "YYYYMMDD"
        date full_date
        int year
        int quarter
        int month
        bool is_weekend
    }
    DIM_CUSTOMER {
        int customer_sk PK "surrogate key"
        int customer_id "natural key"
        string city "SCD Type 2"
        string segment "SCD Type 2"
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

Tiga keputusan desain yang paling penting:

1. **Grain**: satu baris `fact_sales` = **satu item dalam satu order**. Grain harus diputuskan pertama kali, karena menentukan pertanyaan apa yang bisa dijawab. Grain yang terlalu kasar (misalnya per hari) membuat kita tidak bisa menganalisis per produk.
2. **Surrogate key** (`customer_sk`), bukan natural key (`customer_id`). Ini yang memungkinkan satu pelanggan punya lebih dari satu versi riwayat.
3. **Measure yang additive**: `net_amount` disimpan sebagai angka yang bisa dijumlahkan di dimensi apa pun. Rasio seperti *average order value* sebaiknya dihitung saat query, bukan disimpan.

### 2.3 Menyimpan Riwayat: Slowly Changing Dimension (SCD)

Ingat masalah "pelanggan pindah kota" di awal? Ini cara menyelesaikannya:

| Tipe | Perilaku | Kapan dipakai |
|---|---|---|
| **SCD Type 0** | Tidak pernah berubah | Tanggal lahir, tanggal registrasi |
| **SCD Type 1** | Timpa nilai lama | Koreksi typo, atribut yang riwayatnya tidak penting (`dim_product` di demo) |
| **SCD Type 2** | Buat baris versi baru, tutup versi lama | Atribut yang memengaruhi analisis historis: kota, segmen, region sales (`dim_customer` di demo) |
| **SCD Type 3** | Simpan nilai sebelumnya di kolom tambahan (`previous_city`) | Hanya butuh "sebelum vs sesudah" satu kali perubahan |

Implementasi SCD Type 2 di demo dilakukan dalam dua langkah:

```sql
-- demo/sql/02_dimensions.sql
-- Langkah 1: tutup versi lama yang atributnya berubah
UPDATE core.dim_customer AS d
SET valid_to = s.updated_at, is_current = FALSE
FROM staging.stg_customers AS s
WHERE d.customer_id = s.customer_id
  AND d.is_current
  AND (d.city IS DISTINCT FROM s.city OR d.segment IS DISTINCT FROM s.segment);

-- Langkah 2: sisipkan versi baru untuk pelanggan baru & yang barusan ditutup
INSERT INTO core.dim_customer
SELECT nextval('core.seq_customer_sk'), s.customer_id, s.customer_name, s.city, s.segment,
       ..., TIMESTAMP '9999-12-31', TRUE
FROM staging.stg_customers s
WHERE NOT EXISTS (SELECT 1 FROM core.dim_customer d
                  WHERE d.customer_id = s.customer_id AND d.is_current);
```

Lalu saat memuat fakta, kita melakukan **point-in-time join**: pilih versi pelanggan yang berlaku *saat order terjadi*.

```sql
JOIN core.dim_customer c
  ON  c.customer_id = o.customer_id
  AND o.order_ts >= c.valid_from
  AND o.order_ts <  c.valid_to
```

Hasilnya di demo (pelanggan #3 pindah dari Surabaya ke Bali pada 1 Maret 2025):

```text
--- SCD Type 2: riwayat pelanggan #3 ---
customer_sk | customer_id | city     | valid_from          | valid_to            | is_current
          3 |           3 | Surabaya | 1900-01-01 00:00:00 | 2025-03-01 00:00:00 | false
         51 |           3 | Bali     | 2025-03-01 00:00:00 | 9999-12-31 00:00:00 | true

--- Point-in-time: penjualan pelanggan #3 dicatat di kota yang benar ---
bulan   | city     | lines | revenue
2025-01 | Surabaya |     4 |  6510000.00
2025-02 | Surabaya |    13 | 13160000.00
2025-03 | Bali     |     1 |   680000.00
```

Penjualan Januari–Februari **tetap tercatat di Surabaya**. Tanpa SCD Type 2, seluruh riwayat itu akan "pindah" ke Bali, dan laporan revenue per kota bulan lalu akan berubah diam-diam. Ini jenis bug yang sangat sulit dilacak.

### 2.4 Keputusan Fisik yang Paling Berpengaruh

Inilah inti physical design. Saya merangkumnya menjadi enam keputusan.

#### ① Partitioning: membagi tabel agar query bisa "melompati" data

Tabel dibagi menjadi segmen berdasarkan satu kolom, hampir selalu kolom **tanggal**. Ketika query memfilter kolom tersebut, engine hanya membaca partisi yang relevan (*partition pruning*).

```mermaid
flowchart LR
    Q["SELECT SUM(net_amount)<br/>WHERE order_date = '2025-03-15'"] --> P15
    subgraph T["fact_sales — dipartisi per hari"]
        P13["2025-03-13<br/>⛔ dilewati"]
        P14["2025-03-14<br/>⛔ dilewati"]
        P15["2025-03-15<br/>✅ dibaca"]
        P16["2025-03-16<br/>⛔ dilewati"]
    end
```

Di BigQuery, yang biaya on-demand-nya dihitung dari jumlah data yang dipindai, ini langsung berdampak ke tagihan:

```sql
-- BigQuery
CREATE TABLE tokokita.fact_sales
(
  order_id INT64, line_number INT64, order_date DATE,
  customer_sk INT64, product_sk INT64, net_amount NUMERIC
)
PARTITION BY order_date                    -- pruning berdasarkan tanggal
CLUSTER BY customer_sk, product_sk         -- urutkan blok di dalam partisi
OPTIONS (require_partition_filter = TRUE); -- tolak query tanpa filter tanggal
```

> [!TIP]
> `require_partition_filter = TRUE` adalah "pagar pengaman" yang sangat berguna: query yang lupa menulis filter tanggal akan ditolak, bukan diam-diam memindai seluruh tabel dan menghabiskan anggaran.

**Kapan TIDAK perlu partisi?** Tabel kecil (misalnya dimensi berisi ribuan baris), atau ketika partisinya jadi terlalu banyak dan terlalu kecil. Partisi per jam untuk data yang sedikit justru menambah overhead metadata.

#### ② Clustering / Sort Key: mengurutkan data di dalam partisi

Jika partisi itu "laci per tanggal", clustering adalah **mengurutkan isi laci** berdasarkan kolom yang sering difilter atau di-join. Engine menyimpan nilai min/max setiap blok, sehingga blok yang pasti tidak berisi data yang dicari bisa dilewati.

| Platform | Istilah | Catatan |
|---|---|---|
| BigQuery | `CLUSTER BY` (maks. 4 kolom) | Urutan kolom penting: filter harus dimulai dari kolom pertama |
| Snowflake | Micro-partition otomatis + `CLUSTER BY` opsional | Clustering key manual hanya disarankan untuk tabel sangat besar (multi-TB), karena reclustering memakan biaya |
| Redshift | `SORTKEY` (compound / interleaved) | Kolom tanggal hampir selalu kandidat pertama |
| Databricks | Z-order / liquid clustering | Konsep serupa di atas file Delta/Parquet |

Tips memilih kolom: mulai dari kolom yang paling sering muncul di `WHERE` dan `JOIN`, dengan kardinalitas menengah-tinggi (misalnya `customer_sk`, bukan `is_weekend`).

#### ③ Distribution: di node mana sebuah baris disimpan? (warehouse MPP)

Pada Redshift dan Synapse dedicated pool, data disebar ke banyak node. Kalau dua tabel yang di-join berada di node berbeda, data harus dipindahkan lewat jaringan (*shuffle/redistribution*), dan ini mahal.

| Distribution style (Redshift) | Cara kerja | Gunakan untuk |
|---|---|---|
| `KEY` | Baris dengan nilai kolom yang sama ditaruh di slice yang sama | Tabel fakta besar + dimensi besar yang sering di-join pada kolom itu |
| `ALL` | Salinan penuh tabel ada di setiap node | Dimensi kecil yang jarang berubah |
| `EVEN` | Round-robin, rata ke semua slice | Tabel yang tidak ikut join, atau tidak ada pilihan KEY yang jelas |
| `AUTO` (default) | Redshift memilih & mengubah otomatis sesuai ukuran tabel | Titik awal yang aman |

```sql
-- Redshift
CREATE TABLE fact_sales (
    order_id     BIGINT,
    order_date   DATE      SORTKEY,
    customer_sk  BIGINT    DISTKEY,     -- co-locate dengan dim_customer
    product_sk   BIGINT,
    net_amount   DECIMAL(14,2) ENCODE az64
);

CREATE TABLE dim_customer (
    customer_sk  BIGINT DISTKEY,         -- join key yang sama → tanpa shuffle
    city         VARCHAR(64)
);

CREATE TABLE dim_date (...) DISTSTYLE ALL;   -- kecil, disalin ke semua node
```

> [!NOTE]
> BigQuery dan Snowflake tidak meminta kita memilih distribusi; engine-nya yang mengatur. Tetap penting memahami konsepnya, karena *data skew* (satu nilai key mendominasi, misalnya `customer_id = 0` untuk guest checkout) tetap bisa membuat satu worker bekerja jauh lebih berat daripada yang lain.

#### ④ Tipe data & kompresi

Di penyimpanan kolumnar, tipe data yang tepat langsung berarti data yang lebih kecil, kompresi lebih baik, dan scan lebih cepat.

- Simpan uang sebagai `DECIMAL/NUMERIC`, **bukan** `FLOAT` (hindari error pembulatan seperti 0.1 + 0.2 ≠ 0.3).
- Simpan tanggal sebagai `DATE`/`TIMESTAMP`, bukan string. Partisi dan fungsi tanggal butuh ini.
- Surrogate key berupa integer jauh lebih efisien untuk join daripada string panjang atau UUID.
- Di layer raw, `VARCHAR`/`STRING` untuk semua kolom justru disarankan (seperti di demo), supaya perubahan skema dari sumber tidak menggagalkan proses load. Konversi tipe dilakukan di staging.

#### ⑤ Indeks dan constraint

Warehouse kolumnar umumnya **tidak mengandalkan indeks B-tree** seperti database OLTP; perannya digantikan oleh partisi, clustering, dan metadata min/max. Bahkan constraint `PRIMARY KEY`/`FOREIGN KEY` di banyak cloud DWH (Snowflake, BigQuery, Redshift) hanya **informasional** dan tidak dipaksakan. Konsekuensinya: **kualitas data harus dijaga oleh test di pipeline** (lihat 2.5), bukan oleh database.

#### ⑥ Materialisasi: view, table, atau materialized view?

| Bentuk | Disimpan? | Kelebihan | Kekurangan | Gunakan untuk |
|---|---|---|---|---|
| **View** | Tidak (query disimpan) | Selalu up-to-date, tanpa storage | Dihitung ulang setiap kali dibaca | Layer staging, transformasi ringan |
| **Table** | Ya | Cepat dibaca | Harus di-refresh oleh pipeline | Fakta, dimensi, mart yang sering dibaca |
| **Incremental table** | Ya | Refresh murah untuk tabel besar | Logika lebih kompleks | Fakta bervolume besar |
| **Materialized view** | Ya, dikelola engine | Refresh otomatis/inkremental oleh engine | Batasan SQL yang didukung, biaya maintenance | Agregasi yang sering diakses dashboard |

Di demo, staging berupa **view**, core berupa **table** (fakta dimuat **incremental**), dan mart berupa **table** karena dibaca berulang kali oleh dashboard.

### 2.5 Implementasi: Dari Desain ke Sistem yang Berjalan

Desain yang bagus belum berarti apa-apa kalau tidak bisa dijalankan dengan andal setiap hari. Berikut komponen implementasi yang menurut saya wajib ada:

```mermaid
flowchart LR
    A["1. Environment<br/>dev / staging / prod"] --> B["2. Ingestion<br/>EL tool atau script"]
    B --> C["3. Transformasi<br/>SQL / dbt"]
    C --> D["4. Testing<br/>data quality"]
    D --> E["5. Orkestrasi<br/>Airflow / Dagster / scheduler"]
    E --> F["6. Keamanan & Governance<br/>RBAC, masking, lineage"]
    F --> G["7. Monitoring<br/>biaya, freshness, kegagalan"]
```

**1. Pisahkan environment.** Jangan pernah mengembangkan model langsung di production. Minimal punya `dev` dan `prod` (bisa berupa schema atau project/database terpisah).

**2. Ingestion yang dapat diulang.** Setiap baris di raw diberi `_loaded_at` sehingga bisa dilacak kapan masuk.

**3. Transformasi sebagai kode.** Semua SQL disimpan di Git, di-review lewat pull request, dan dijalankan berurutan sesuai dependensi. Di demo, `run_pipeline.py` menjalankan file `01_` → `04_` secara berurutan (konsep yang sama dengan `dbt run`).

**4. Data quality test.** Ini bagian yang paling sering dilewati mahasiswa (termasuk saya dulu). Di demo ada 8 test yang dijalankan otomatis setelah setiap load:

```text
  PASS       fact_sales_grain_unique                 # tidak ada duplikat grain
  PASS       fact_sales_fk_customer                  # semua FK punya pasangan
  PASS       fact_sales_fk_product
  PASS       fact_sales_fk_date
  PASS       dim_customer_one_current_row            # tiap pelanggan tepat 1 versi aktif
  PASS       dim_customer_no_overlapping_versions    # periode SCD2 tidak tumpang tindih
  PASS       net_amount_not_negative
  PASS       mart_reconciles_with_core               # total mart = total fakta
```

Polanya sederhana: setiap test adalah query yang **mengembalikan jumlah baris yang melanggar aturan**. Lolos = 0.

```sql
-- name: dim_customer_one_current_row
SELECT COUNT(*) FROM (
    SELECT customer_id FROM core.dim_customer
    GROUP BY 1 HAVING SUM(CASE WHEN is_current THEN 1 ELSE 0 END) <> 1
);
```

**5. Orkestrasi.** Pipeline harus berjalan terjadwal, dengan retry dan alert ketika gagal. Contoh DAG Airflow sederhana:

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

**6. Keamanan.** Prinsip *least privilege* melalui role: analyst sales hanya bisa membaca `mart_sales`, bukan `raw`. Kolom sensitif (email, nomor HP) di-mask untuk role yang tidak berhak.

**7. Monitoring biaya.** Di cloud, query yang buruk bukan hanya lambat; query itu juga **mahal**. Pasang budget alert, batasi ukuran compute per tim, dan aktifkan auto-suspend.

### 2.6 Checklist Physical Design

Sebelum sebuah tabel masuk production, saya biasanya memeriksa daftar ini:

- [ ] Grain tabel sudah tertulis jelas di dokumentasi
- [ ] Tabel fakta besar dipartisi berdasarkan kolom tanggal yang paling sering difilter
- [ ] Kolom clustering/sort key dipilih berdasarkan pola `WHERE`/`JOIN` nyata, bukan tebakan
- [ ] (MPP) Fakta & dimensi besar memakai distribution key yang sama dengan kolom join
- [ ] Uang memakai `DECIMAL`, tanggal memakai `DATE/TIMESTAMP`, key memakai integer
- [ ] Ada test untuk keunikan grain, foreign key, dan not-null
- [ ] Ada strategi incremental + cara melakukan *full refresh* jika diperlukan
- [ ] Hak akses mengikuti least privilege; kolom PII di-mask

---

## Bagian 3 — Data Mart Development

### 3.1 Apa Itu Data Mart, dan Kenapa Tidak Langsung Pakai Warehouse Saja?

Kalau data warehouse adalah **gudang pusat** sebuah supermarket, data mart adalah **rak-rak etalase** di tiap lorong: isinya sudah dipilih, dikelompokkan, dan disusun supaya pembeli tertentu cepat menemukan yang mereka cari.

Data mart = **subset data warehouse yang berfokus pada satu subjek, departemen, atau use case** (sales, marketing, finance, supply chain).

Kenapa perlu?

- **Kesederhanaan.** Tim marketing tidak perlu memahami 200 tabel di core. Mereka cukup melihat `mart_marketing.customer_rfm`.
- **Performa.** Data sudah di-join dan diagregasi sesuai kebutuhan, jadi dashboard tidak perlu melakukan join berat setiap kali dibuka.
- **Keamanan.** Hak akses bisa diberikan per mart. Tim sales tidak perlu melihat data gaji di mart HR.
- **Kepemilikan.** Setiap mart punya "pemilik" bisnis yang jelas dan definisi metrik yang disepakati.

### 3.2 Tiga Pendekatan: Dependent, Independent, Hybrid

```mermaid
flowchart TB
    subgraph Dep["✅ Dependent data mart — top-down / Inmon-style"]
        S1[(Sumber)] --> EDW[(Enterprise DW)]
        EDW --> M1[Mart Sales]
        EDW --> M2[Mart Marketing]
        EDW --> M3[Mart Finance]
    end
```

```mermaid
flowchart TB
    subgraph Indep["⚠️ Independent data mart — langsung dari sumber"]
        S2[(Sumber A)] --> N1[Mart Sales]
        S3[(Sumber B)] --> N2[Mart Marketing]
        S2 --> N2
    end
```

| Pendekatan | Cara kerja | Kelebihan | Kekurangan |
|---|---|---|---|
| **Dependent** | Mart dibangun dari warehouse pusat | Satu sumber kebenaran; angka konsisten antartim | Butuh warehouse pusat dulu; awal proyek lebih lama |
| **Independent** | Mart dibangun langsung dari sumber, berdiri sendiri | Cepat jadi, cocok untuk proof-of-concept | Rawan **silo**: "revenue" versi Sales ≠ versi Finance |
| **Hybrid** | Sebagian dari warehouse, sebagian dari sumber tambahan | Fleksibel | Perlu governance yang disiplin |

Perdebatan klasik di dunia data warehouse adalah **Inmon vs Kimball**:

- **Bill Inmon (top-down):** bangun Enterprise Data Warehouse ternormalisasi (3NF) dulu, lalu turunkan data mart dimensional dari sana.
- **Ralph Kimball (bottom-up):** bangun data mart dimensional satu per satu per proses bisnis, tetapi semuanya **wajib memakai dimensi yang sama (conformed dimensions)**, sehingga kumpulan mart itu membentuk warehouse yang terintegrasi melalui **bus architecture**.

Dalam praktik cloud modern, yang paling sering saya lihat adalah perpaduan: layer core dimodelkan secara dimensional dengan conformed dimensions (ala Kimball), lalu mart berupa tabel/view turunan per tim (dependent). Pendekatan inilah yang dipakai demo TokoKita.

### 3.3 Alat Perencanaan: Enterprise Bus Matrix

Bus matrix adalah tabel sederhana yang sangat ampuh: **baris = proses bisnis, kolom = dimensi**. Tanda ✔ berarti proses tersebut memakai dimensi itu. Matriks ini memaksa kita menyepakati definisi dimensi bersama *sebelum* membangun mart.

| Proses Bisnis ↓ / Dimensi → | Date | Customer | Product | Store/City | Promotion | Channel |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| **Penjualan** (mart_sales) | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| **Profil pelanggan** (mart_marketing) | ✔ | ✔ | | ✔ | ✔ | ✔ |
| **Retur barang** | ✔ | ✔ | ✔ | ✔ | | |
| **Inventori harian** | ✔ | | ✔ | ✔ | | |
| **Kampanye iklan** | ✔ | | ✔ | | ✔ | ✔ |

Cara membacanya: karena `Date`, `Customer`, dan `Product` dipakai hampir semua proses, ketiganya **harus** dibangun sebagai conformed dimension terlebih dahulu. Kalau mart Retur memakai definisi "Product" yang berbeda dari mart Penjualan, kita tidak akan pernah bisa menghitung *return rate per kategori* dengan benar.

### 3.4 Langkah-Langkah Membangun Data Mart

Ini proses yang saya ikuti, dan menurut saya bisa dipakai untuk proyek nyata:

```mermaid
flowchart LR
    A["1. Wawancara<br/>stakeholder"] --> B["2. Tentukan<br/>pertanyaan & KPI"]
    B --> C["3. Tetapkan<br/>grain"]
    C --> D["4. Pilih fakta &<br/>conformed dims"]
    D --> E["5. Bangun &<br/>materialisasi"]
    E --> F["6. Test &<br/>rekonsiliasi"]
    F --> G["7. Serve & beri<br/>akses"]
    G -->|feedback| B
```

**Langkah 1–2: Mulai dari pertanyaan, bukan dari data.** Kesalahan paling umum adalah membangun mart berisi "semua kolom yang tersedia". Mulailah dengan bertanya: keputusan apa yang mau diambil dengan data ini?

| Tim | Pertanyaan bisnis | KPI |
|---|---|---|
| Sales | Kategori & kota mana yang tumbuh paling cepat? | Revenue, jumlah order, AOV (*average order value*) |
| Marketing | Pelanggan mana yang layak diberi program loyalitas? | Recency, Frequency, Monetary (RFM) |

**Langkah 3: Tetapkan grain mart.** Mart sales di demo memakai grain **per hari × kategori × kota**. Cukup detail untuk dashboard tren, tapi jauh lebih kecil dari fakta per order line.

**Langkah 4–5: Bangun dari core.** Perhatikan bahwa mart hanya membaca dari `core.*`, tidak pernah dari `raw` atau `staging`:

```sql
-- demo/sql/04_data_marts.sql
CREATE OR REPLACE TABLE mart_sales.daily_sales_by_category AS
SELECT
    d.full_date, d.year, d.month,
    p.category,
    c.city,                                   -- kota SAAT transaksi (SCD2)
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

Ada keputusan bisnis yang menarik di sini: mart **Sales** memakai kota *saat transaksi terjadi* (versi historis SCD2), karena pertanyaan mereka adalah "di mana penjualan terjadi". Sebaliknya, mart **Marketing** memakai kota *terkini* (`is_current = TRUE`), karena mereka ingin mengirim promo ke alamat pelanggan sekarang. **Data yang sama, dua mart, dua kebutuhan berbeda**, dan keduanya benar. Inilah alasan konkret kenapa kita perlu data mart.

```sql
-- mart_marketing: label pelanggan berdasarkan RFM sederhana
CASE
    WHEN NTILE(3) OVER (ORDER BY b.monetary  DESC) = 1
     AND NTILE(3) OVER (ORDER BY b.frequency DESC) = 1 THEN 'Champion'
    WHEN NTILE(3) OVER (ORDER BY b.monetary  DESC) = 1 THEN 'Big Spender'
    WHEN NTILE(3) OVER (ORDER BY b.frequency DESC) = 1 THEN 'Loyal'
    ELSE 'Regular'
END AS customer_label
```

Hasil di demo:

```text
customer_label | customers | avg_monetary
Champion       |        12 |   37056250
Big Spender    |         5 |   35338400
Loyal          |         5 |   26326800
Regular        |        28 |   21855571
```

**Langkah 6: Rekonsiliasi.** Total revenue di mart **harus** sama dengan total di tabel fakta. Test `mart_reconciles_with_core` di demo memastikan hal ini. Kalau angkanya beda, pasti ada join yang menggandakan atau membuang baris.

**Langkah 7: Serve dengan hak akses yang tepat.**

```sql
-- Snowflake / Redshift (pola serupa di BigQuery dengan IAM per dataset)
CREATE ROLE sales_analyst;
GRANT USAGE  ON SCHEMA mart_sales TO ROLE sales_analyst;
GRANT SELECT ON ALL TABLES IN SCHEMA mart_sales TO ROLE sales_analyst;
-- Tidak ada GRANT ke schema raw/staging/core → analyst tidak bisa melihat data mentah
```

### 3.5 Bentuk Fisik Data Mart

Data mart tidak harus berupa database terpisah. Pilihannya:

| Opsi | Contoh | Kapan dipakai |
|---|---|---|
| **Schema terpisah** di warehouse yang sama | `mart_sales`, `mart_marketing` (demo ini) | Paling umum di cloud; murah, mudah diatur hak aksesnya |
| **View / materialized view** | `mart_sales.v_daily_sales` | Volume kecil atau butuh data paling segar |
| **Database/project terpisah** | Project BigQuery khusus Finance | Butuh isolasi biaya/keamanan yang ketat |
| **Semantic layer** | dbt Semantic Layer, LookML, Power BI dataset | Ingin definisi metrik dipakai ulang di banyak tool BI |

### 3.6 Kapan Membuat Data Mart Baru (dan Kapan Jangan)

**Buat mart baru jika:**
- Ada tim dengan pertanyaan berulang dan KPI yang jelas.
- Query dashboard ke core terlalu berat atau terlalu mahal.
- Ada kebutuhan isolasi akses (misalnya data HR atau finansial).

**Jangan buat mart baru jika:**
- Hanya untuk satu laporan sekali pakai (cukup query ad-hoc atau view).
- Isinya hampir sama dengan mart lain. Lebih baik perluas mart yang ada.
- Belum ada conformed dimension untuk subjek tersebut. Bereskan core dulu, kalau tidak akan lahir silo baru.

---

## 4. Menyatukan Semuanya: Arsitektur End-to-End

Berikut gambaran lengkap bagaimana ketiga topik saling terhubung:

```mermaid
flowchart LR
    subgraph SRC["Sumber Data"]
        APP[(App DB<br/>PostgreSQL)]
        ADS[Google Ads API]
        CSV[Spreadsheet<br/>gudang]
    end

    subgraph DWH["Cloud Data Warehouse"]
        direction LR
        RAW["RAW / Bronze<br/>apa adanya<br/>+ _loaded_at"]
        STG["STAGING / Silver<br/>bersih, tipe benar<br/>VIEW"]
        CORE["CORE / Gold<br/>star schema<br/>SCD2, incremental<br/>partition + cluster"]
        subgraph MARTS["DATA MARTS"]
            MS[mart_sales]
            MM[mart_marketing]
            MF[mart_finance]
        end
        RAW --> STG --> CORE
        CORE --> MS
        CORE --> MM
        CORE --> MF
    end

    subgraph CON["Konsumen"]
        DASH[Dashboard BI]
        NB[Notebook / ML]
        REV[Reverse ETL ke CRM]
    end

    APP -->|"EL: Airbyte / Fivetran / CDC"| RAW
    ADS --> RAW
    CSV --> RAW
    MS --> DASH
    MM --> REV
    MM --> NB
    MF --> DASH

    ORCH{{"Orkestrasi + Test<br/>Airflow · dbt test"}} -.-> STG
    ORCH -.-> CORE
    ORCH -.-> MARTS
```

| Topik | Peran dalam arsitektur | Pertanyaan yang dijawab |
|---|---|---|
| **Cloud DWH & ELT** | Platform dan cara data mengalir masuk | *Di mana data disimpan dan bagaimana data masuk?* |
| **Physical Design & Implementasi** | Bagaimana core disimpan, dijalankan, dan dijaga | *Bagaimana supaya cepat, murah, benar, dan andal?* |
| **Data Mart** | Lapisan penyajian per kebutuhan bisnis | *Bagaimana data sampai ke tangan pengguna dalam bentuk yang mereka pahami?* |

---

## 5. Hands-on: Menjalankan Mini Warehouse TokoKita

Semua contoh kode di artikel ini berasal dari proyek yang bisa kamu jalankan sendiri dalam waktu kurang dari satu menit. Saya memakai **DuckDB**, sebuah database analitik kolumnar yang berjalan di laptop tanpa server dan tanpa akun cloud, supaya siapa pun bisa mencobanya.

```bash
git clone https://github.com/<username>/data-warehouse-handbook.git
cd data-warehouse-handbook/demo
pip install -r requirements.txt
python run_pipeline.py
```

Apa yang terjadi saat skrip dijalankan:

1. **Batch 1 (Jan–Feb 2025):** 50 pelanggan, 20 produk, dan 400 order dengan data yang sengaja dibuat "kotor" dimuat ke `raw`.
2. Transformasi berjalan: `staging` → `core` (dim + fakta) → `mart_*`, lalu 8 test dijalankan.
3. **Batch 2 (Mar 2025):** tiga pelanggan pindah kota ke Bali dan 150+ order baru masuk.
4. Pipeline dijalankan ulang. Fakta dimuat secara **incremental** (hanya baris baru), dan dimensi pelanggan mencatat riwayat lewat **SCD Type 2**.

```text
fact_sales: 969 baris setelah batch 1 -> 1334 setelah batch 2
            (+365 baris baru, baris lama tidak diproses ulang)
```

Struktur repo:

```text
data-warehouse-handbook/
├── README.md                ← artikel ini
└── demo/
    ├── run_pipeline.py      ← orkestrator: EL + transformasi + test
    ├── requirements.txt
    └── sql/
        ├── 01_staging.sql   ← pembersihan & standardisasi (VIEW)
        ├── 02_dimensions.sql← dim_date, dim_product (SCD1), dim_customer (SCD2)
        ├── 03_fact_sales.sql← fakta grain order-line, incremental, point-in-time join
        ├── 04_data_marts.sql← mart_sales & mart_marketing
        └── 05_tests.sql     ← 8 data quality test
```

> [!TIP]
> Ingin melangkah lebih jauh? Coba port folder `sql/` ke **dbt** (`dbt-duckdb` adapter), atau ke BigQuery sandbox (gratis) dan tambahkan `PARTITION BY` + `CLUSTER BY` pada `fact_sales`. Bandingkan jumlah byte yang dipindai sebelum dan sesudahnya di *query plan*.

---

## 6. Kesalahan Umum yang Saya Temui

| ❌ Kesalahan | Kenapa bermasalah | ✅ Lebih baik |
|---|---|---|
| Tidak menetapkan grain fakta | Double counting saat join; angka "aneh" | Tulis grain sebagai komentar di atas DDL, lalu buat test unik untuk grain |
| Memakai natural key sebagai PK dimensi | Tidak bisa menyimpan riwayat (SCD2) | Pakai surrogate key |
| Join fakta ke dimensi SCD2 tanpa rentang waktu | Satu baris fakta terduplikasi untuk setiap versi dimensi | Point-in-time join (`valid_from`/`valid_to`) |
| Menyimpan uang sebagai `FLOAT` | Error pembulatan | `DECIMAL/NUMERIC` |
| `SELECT *` pada tabel kolumnar besar | Memindai semua kolom; lambat & mahal | Pilih kolom yang dibutuhkan saja |
| Tabel fakta besar tanpa partisi | Setiap query memindai seluruh riwayat | Partisi per tanggal + wajibkan filter partisi |
| Setiap tim membuat mart sendiri langsung dari sumber | "Revenue" punya lima versi berbeda | Dependent mart + conformed dimensions + bus matrix |
| Tidak ada test | Data rusak baru ketahuan saat rapat direksi | Test grain, FK, not-null, dan rekonsiliasi di setiap run |

---

## 7. Penutup

Kalau harus merangkum artikel ini dalam tiga kalimat:

1. **Cloud data warehouse dan ELT** memindahkan kerja berat ke dalam warehouse, sehingga data mentah bisa disimpan dan logika bisnis bisa diubah kapan saja dengan SQL.
2. **Physical design** menentukan apakah warehouse kita cepat dan hemat atau lambat dan mahal. Partisi, clustering, distribusi, tipe data, dan materialisasi adalah tuas utamanya, dan test adalah pengamannya.
3. **Data mart** membawa data ke tangan pengguna dalam bentuk yang mereka pahami. Kuncinya adalah membangunnya dari core yang memakai conformed dimensions, supaya semua orang di perusahaan membicarakan angka yang sama.

Hal yang paling saya pelajari dari mengerjakan proyek kecil ini: **konsep data warehouse baru benar-benar "klik" ketika kita melihatnya rusak**. Saya baru memahami kenapa SCD Type 2 penting setelah melihat sendiri penjualan bulan Januari "berpindah" ke Bali. Jadi, clone repo ini, ubah datanya, rusak sesuatu, lalu lihat test mana yang gagal. Itu cara belajar tercepat.

Terima kasih sudah membaca! Masukan dan diskusi sangat terbuka. Silakan buka *Issue* di repo ini atau hubungi saya di [LinkedIn kamu].

---

## 8. Referensi

**Buku**
1. Kimball, R., & Ross, M. (2013). *The Data Warehouse Toolkit: The Definitive Guide to Dimensional Modeling* (3rd ed.). Wiley.
2. Inmon, W. H. (2005). *Building the Data Warehouse* (4th ed.). Wiley.
3. Reis, J., & Housley, M. (2022). *Fundamentals of Data Engineering*. O'Reilly Media.

**Dokumentasi & artikel resmi** (diakses Desember 2026)

4. Google Cloud. *Introduction to partitioned tables.* https://cloud.google.com/bigquery/docs/partitioned-tables
5. Google Cloud. *Introduction to clustered tables.* https://cloud.google.com/bigquery/docs/clustered-tables
6. Snowflake. *Micro-partitions & Data Clustering.* https://docs.snowflake.com/en/user-guide/tables-clustering-micropartitions
7. Snowflake. *Clustering Keys & Clustered Tables.* https://docs.snowflake.com/en/user-guide/tables-clustering-keys
8. Amazon Web Services. *Distribution styles — Amazon Redshift.* https://docs.aws.amazon.com/redshift/latest/dg/c_choosing_dist_sort.html
9. dbt Labs. *Configure incremental models.* https://docs.getdbt.com/docs/build/incremental-models
10. dbt Labs. *About incremental models.* https://docs.getdbt.com/docs/build/incremental-models-overview
11. Databricks. *What is the medallion lakehouse architecture?* https://docs.databricks.com/aws/en/lakehouse/medallion
12. Kimball Group. *Enterprise Data Warehouse Bus Matrix.* https://www.kimballgroup.com/data-warehouse-business-intelligence-resources/kimball-techniques/dimensional-modeling-techniques/enterprise-data-warehouse-bus-matrix/
13. Kimball Group. *Enterprise Data Warehouse Bus Architecture.* https://www.kimballgroup.com/data-warehouse-business-intelligence-resources/kimball-techniques/dimensional-modeling-techniques/enterprise-data-warehouse-bus-architecture/
14. DuckDB. *Documentation.* https://duckdb.org/docs/

**Materi perkuliahan**

15. [Nama Mata Kuliah], [Nama Dosen]. Materi: *Cloud Data Warehouse & ETL/ELT*, *Physical Design & Data Warehouse Implementation*, *Data Mart Development*. [Universitas], 2026.

---

<sub>📝 Artikel ini ditulis sebagai bagian dari portofolio Data Engineering. Seluruh data di demo bersifat sintetis; "TokoKita" adalah perusahaan fiktif.</sub>
