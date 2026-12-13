# Product Requirements Document (PRD)
## Aplikasi Pencatatan Keuangan Bank Sampah (Flutter + Google Sheets)

- **Versi Dokumen:** 1.0 (MVP)
- **Target Platform:** Android (HP Pengurus)
- **Tech Stack Utama:** Flutter `3.50.1` (Dart `3.14.0`), SQLite lokal (Offline-First), Google Sign-In, Google Drive API v3, Google Sheets API v4

---

## 1. Ringkasan Produk & Tujuan
Aplikasi Android untuk pengurus **Bank Sampah** guna mencatat tabungan uang nasabah dari hasil setor sampah maupun penarikan saldo secara cepat, akurat, dan transparan.

Seluruh data aplikasi menggunakan **Google Sheets di Google Drive milik akun Bank Sampah sendiri** sebagai database utama (*serverless / Bring Your Own Drive*). Saat pengurus login dengan akun Google bersama di satu atau beberapa HP Android, aplikasi otomatis membuat Spreadsheet (jika belum ada) atau langsung terhubung ke Spreadsheet yang sudah ada, dengan dukungan mode **offline-first** agar tetap bisa digunakan di lokasi penimbangan tanpa sinyal.

---

## 2. Pengguna & Model Akses
- **Target Pengguna:** Pengurus / Petugas Bank Sampah (internal).
- **Model Akses (Model A — 1 Akun Google Bersama):**
  - Seluruh HP pengurus login menggunakan **1 akun Google resmi milik Bank Sampah**.
  - **Tanpa PIN / Tanpa pilihan profil petugas** di dalam aplikasi — setelah login Google, aplikasi langsung siap dipakai mencatat.
  - Aplikasi tetap mencatat metadata teknis `source_device` (nama/ID perangkat) secara otomatis di kolom Sheet untuk membantu pelacakan jika terjadi perbedaan data antar HP.

---

## 3. Ruang Lingkup Fitur (MVP)

### 3.1 Autentikasi & Inisialisasi Google Sheets Otomatis
1. Pengurus login menggunakan tombol **Masuk dengan Google** (`google_sign_in`).
2. Aplikasi meminta OAuth scope minimal yang aman:
   - `https://www.googleapis.com/auth/drive.file`
   - `email` / `profile`
3. Setelah login berhasil:
   - Aplikasi mencari file di Google Drive dengan metadata `appProperties: { "app": "banksampah_db" }`.
   - **Jika belum ada:** Aplikasi otomatis membuat file Spreadsheet baru bernama `Database_Bank_Sampah` lengkap dengan 3 tab (`Nasabah`, `Transaksi`, `RiwayatAdminFee`), baris header, entri awal potongan admin default `2%` pada `RiwayatAdminFee`, dan rumus `SUMIFS` pada tab `Nasabah`.
   - **Jika sudah ada:** Aplikasi langsung mengikat `spreadsheetId` tersebut dan mengunduh data ke database lokal HP (SQLite) agar siap dipakai secara offline maupun online.
4. **Penting untuk Multi-HP:** Semua build APK (debug & release) harus berada dalam **1 Google Cloud Project yang sama** (dengan SHA-1 terdaftar di GCP tersebut) agar scope `drive.file` dari HP ke-2 otomatis memiliki akses ke file yang dibuat oleh HP ke-1 dengan akun Google yang sama.

### 3.2 Pencatatan Setor Sampah (Masuk Saldo Uang)
- **Input Nama Penyetor (Smart Autocomplete & Auto-Register):**
  - Pada setoran **pertama kali**, pengurus cukup mengetik nama nasabah baru di kolom nama. Saat transaksi disimpan, nama tersebut otomatis terdaftar ke daftar `Nasabah`.
  - Pada setoran **kedua dan seterusnya**, ketika pengurus mengetik beberapa huruf awal nama (mis. `"Bu S..."`), aplikasi langsung menampilkan daftar saran nama nasabah yang cocok beserta **saldo terkini** mereka.
- **Input Jumlah Sampah (`kg`) & Harga (`Rp`) + Potongan Admin Otomatis:**
  - Pengurus **tidak perlu** memilih jenis sampah maupun mengisi/menghitung harga per kg.
  - Pengurus hanya mengisi langsung:
    1. **Jumlah Sampah (`kg`)** — langsung ditulis berapa kg (mendukung desimal, mis. `2.5`).
    2. **Harga / Nominal Kotor (`Rp`)** — langsung ditulis nominal uang rupiahnya (mis. `10000`).
  - **Perhitungan Potongan Admin Otomatis:**
    - Aplikasi mengambil persentase admin aktif terbaru (default awal **`2%`**, sesuai pengaturan).
    - `potongan_admin = pembulatan ke Rupiah terdekat dari (nominal_kotor × persen_admin / 100)` (mis. `2% × Rp 10.000 = Rp 200`, atau `Rp 24,6 → Rp 25`).
    - `saldo_bersih = nominal_kotor - potongan_admin` (mis. `Rp 9.800` masuk ke saldo nasabah).
    - Sebelum disimpan, aplikasi menampilkan rincian jelas: **Harga Kotor**, **Potongan Admin (`X%`)**, dan **Masuk Saldo Nasabah (Bersih)**.

### 3.3 Pencatatan Tarik Saldo (Penarikan Uang Nasabah)
- Pengurus mengetik beberapa huruf awal nama nasabah pada kolom autocomplete.
- Aplikasi langsung menampilkan **Saldo Tersedia** milik nasabah tersebut.
- Pengurus menginput **Nominal Penarikan** dan **Catatan** (opsional).
- **Validasi:** Aplikasi mencegah/memperingatkan jika nominal penarikan melebihi saldo nasabah yang tersedia (mencegah saldo minus secara tidak sengaja).
- **Akses History Penarikan:** Tersedia tombol/tautan untuk membuka layar **History Penarikan (Permanen)** guna melihat seluruh log penarikan yang tercatat.

### 3.4 Manajemen Nasabah & Buku Besar Saldo
- Daftar seluruh nasabah lengkap dengan kolom pencarian cepat dan ringkasan **Total Saldo**.
- Halaman Detail Nasabah menampilkan:
  - Total uang masuk (setor)
  - Total uang keluar (tarik)
  - Saldo aktif saat ini
  - Riwayat lengkap setiap transaksi setor & tarik.

### 3.5 Riwayat Transaksi (Lengkap & Terfilter)
- Halaman/tab khusus **Riwayat** yang menampilkan seluruh transaksi **Setor** dan **Tarik** dari semua nasabah, diurutkan dari yang terbaru.
- **Pencarian & Filter:**
  - Cari berdasarkan **Nama Nasabah** atau catatan transaksi.
  - Filter berdasarkan **Tipe** (`Semua` | `Setor` | `Tarik`).
  - Filter berdasarkan **Periode/Tanggal** (Hari Ini, Minggu Ini, Bulan Ini, atau rentang tanggal khusus).
  - Filter **Status** (`Aktif` | `Batal`).
- **Ringkasan Sesuai Filter:** Menampilkan total berat sampah (`kg`), total uang masuk bersih (`Setor`), total potongan admin (`Rp`), dan total uang keluar (`Tarik`) untuk daftar yang sedang ditampilkan.
- **Indikator Sync per Baris:** Menampilkan tanda apakah transaksi sudah tersimpan di Google Sheets (`SYNCED`) atau masih di antrean HP (`PENDING`).
- **Detail & Pembatalan:** Klik item riwayat untuk melihat rincian lengkap (waktu, berat, harga, saldo akhir saat transaksi, `source_device`) dan tombol batalkan transaksi jika diperlukan.

### 3.6 History Penarikan (Permanen)
- Layar khusus (*read-only*) yang dapat dibuka dari **Form Tarik Saldo** (dengan tombol kembali ke Form Tarik Saldo) dan berlabel **`Permanen`** di AppBar.
- **Banner Informasi Permanen:** Menampilkan penjelasan bahwa catatan penarikan **tidak dapat dihapus** dan tercatat permanen di log Google Sheets untuk menjaga transparansi pembukuan pengurus.
- **Pencarian & Filter Periode:**
  - Kolom pencarian berdasarkan **Nama Nasabah** atau catatan.
  - Chip filter periode: `Semua`, `Hari Ini`, `Minggu Ini`, dan `Bulan Ini`.
- **Kartu Ringkasan Penarikan:** Menampilkan **`Total Penarikan Tercatat`** (total Rupiah) dan jumlah transaksi penarikan sesuai filter aktif.
- **Daftar Log Penarikan Permanen:** Diurutkan dari yang terbaru, menampilkan avatar inisial nasabah, nama nasabah, badge status sync (`SYNCED` / `PENDING`), tanggal & waktu, nominal penarikan (`- Rp ...`), catatan, dan label **`Permanen`** tanpa tombol hapus maupun pembatalan.

### 3.7 Pembatalan / Koreksi Transaksi Setor (Audit-Safe)
- Untuk menjaga keakuratan pencatatan uang di sistem multi-HP, transaksi yang sudah tersimpan **tidak dihapus permanen** dari Google Sheets.
- Khusus untuk transaksi **Penarikan (`TARIK`)**, catatan bersifat **permanen** dan tidak dapat dihapus maupun dibatalkan dari aplikasi.
- Untuk kesalahan input pada transaksi **Setor (`SETOR`)**, pengurus dapat menekan **Batalkan Transaksi** pada halaman Riwayat atau Detail Nasabah; aplikasi menandai status menjadi `BATAL` sehingga perhitungan saldo otomatis menyesuaikan dan jejak audit uang tetap utuh.

### 3.8 Pengaturan Persentase Admin & Riwayat Perubahan Permanen
- **Persentase Admin Default:** Saat Spreadsheet pertama kali dibuat, sistem menetapkan potongan admin awal sebesar **`2%`**.
- **Ubah di Menu Pengaturan:** Pengurus dapat mengubah persentase potongan admin (rentang `0%`–`100%`, mendukung desimal misalnya `2.5%`) beserta catatan alasan perubahan (opsional).
- **Riwayat Permanen (*Append-Only* & Tidak Bisa Dihapus):**
  - Setiap perubahan persentase admin **tidak menimpa atau menghapus** nilai lama di Spreadsheet, melainkan **menambah baris baru** ke tab `RiwayatAdminFee`.
  - Di dalam aplikasi **tidak disediakan fitur hapus** untuk riwayat perubahan pengaturan admin.
- **Berlaku ke Depan (*Forward-Only*):** Perubahan persentase hanya berlaku untuk transaksi **Setor Sampah** yang dicatat setelah perubahan dilakukan. Transaksi lama tetap menyimpan snapshot `persen_admin` dan `potongan_admin` pada saat transaksi itu terjadi sehingga histori saldo tidak berubah.
- **Sinkronisasi Multi-HP:** Ketika akun Google Bank Sampah di-login-kan di HP lain atau setelah instalasi ulang, aplikasi menarik tab `RiwayatAdminFee` dari Google Sheets—persentase aktif otomatis mengikuti entri terbaru dan seluruh riwayat perubahan dari awal tetap tampil lengkap.

### 3.9 Mode Offline-First & Sinkronisasi Multi-HP
- **Database Lokal (SQLite):** Seluruh baca/tulis aplikasi sehari-hari berjalan cepat di penyimpanan lokal HP.
- **Antrean Sync (`PENDING` $\rightarrow$ `SYNCED`):**
  - Saat internet mati atau lemah di lapangan, transaksi Setor/Tarik, Nasabah baru, maupun perubahan persentase admin langsung tersimpan di HP dengan status `PENDING`.
  - Saat koneksi internet kembali normal (atau saat pengurus menekan tombol **Sinkronkan Sekarang**), aplikasi:
    1. Mengirim data `PENDING` ke Google Sheets (`append` untuk transaksi, nasabah, dan log perubahan admin dengan pengecekan `UUID` agar tidak duplikat jika koneksi putus di tengah jalan).
    2. Menarik pembaruan terbaru secara bertahap (*incremental sync*) dari Google Sheets (`Nasabah`, `Transaksi`, `RiwayatAdminFee`) agar data dan histori pengaturan yang diinput dari HP pengurus lain ikut masuk ke HP ini tanpa mengunduh ulang seluruh riwayat dari awal setiap kali sync.
- **Indikator Status Sync:** Di beranda selalu tampil status koneksi & jumlah data yang belum tersinkron (mis. *"3 data menunggu sinkronisasi"*).

---

## 4. Desain Skema Database Google Sheets

Spreadsheet bernama **`Database_Bank_Sampah`** memiliki 3 tab utama. Seluruh transaksi dan riwayat pengaturan menggunakan pola **Buku Besar (*Append-Only*)**—aplikasi **tidak pernah menimpa atau menghapus baris histori** agar aman dari bentrok (*race condition*) multi-HP serta menjaga jejak audit permanen.

### Tab 1: `Nasabah`
| Kolom | Nama Field | Tipe / Keterangan |
| :--- | :--- | :--- |
| A | `id` | Number (ID berurutan untuk dibaca pengurus) |
| B | `nama` | String (Nama nasabah) |
| C | `created_at` | ISO-8601 Timestamp |
| D | `updated_at` | ISO-8601 Timestamp |
| E | `total_setor` | Formula Sheet: `=SUMIFS(Transaksi!I:I, Transaksi!C:C, A2, Transaksi!B:B, "SETOR", Transaksi!J:J, "AKTIF")` |
| F | `total_tarik` | Formula Sheet: `=SUMIFS(Transaksi!I:I, Transaksi!C:C, A2, Transaksi!B:B, "TARIK", Transaksi!J:J, "AKTIF")` |
| G | `saldo_saat_ini` | Formula Sheet: `=E2-F2` |
| H | `_sync_id` | UUID v4 internal, kolom disembunyikan; kunci deduplikasi dan relasi lokal |

> *Catatan:* Di aplikasi Flutter, saldo tetap dihitung dari tabel transaksi lokal (SQLite) agar akurat dalam kondisi offline, sedangkan kolom E–G di Sheet memudahkan pengurus melihat rekap saldo langsung saat membuka Google Sheets dari komputer.

### Tab 2: `Transaksi` (Append-Only Ledger)
| Kolom | Nama Field | Tipe / Keterangan |
| :--- | :--- | :--- |
| A | `id` | Number (ID berurutan untuk dibaca pengurus) |
| B | `tipe` | Enum: `SETOR` \| `TARIK` |
| C | `nasabah_id` | Number (referensi ke `Nasabah.id`) |
| D | `nasabah_nama` | String (Snapshot nama saat transaksi agar mudah dibaca di Sheet) |
| E | `jumlah_kg` | Number (Jumlah sampah dalam kg yang ditulis langsung; kosong/`0` untuk `TARIK`) |
| F | `nominal_kotor` | Number (Harga/nominal sebelum potongan admin; untuk `TARIK` sama dengan `total_bersih`) |
| G | `persen_admin` | Number (Persentase admin yang berlaku saat transaksi, mis. `2` untuk `SETOR`; `0` untuk `TARIK`) |
| H | `potongan_admin` | Number (Rupiah potongan admin hasil pembulatan terdekat, mis. `200`; `0` untuk `TARIK`) |
| I | `total_bersih` | Number (Rupiah bersih yang masuk ke saldo nasabah untuk `SETOR`, atau nominal penarikan untuk `TARIK`) |
| J | `status` | Enum: `AKTIF` \| `BATAL` |
| K | `catatan` | String (Opsional) |
| L | `tanggal_waktu` | ISO-8601 Timestamp (Waktu input aktual di HP) |
| M | `source_device` | String (Info perangkat penginput) |
| N | `synced_at` | ISO-8601 Timestamp (Waktu berhasil masuk Sheet) |
| O | `_sync_id` | UUID v4 internal untuk transaksi, kolom disembunyikan |
| P | `_nasabah_sync_id` | UUID v4 internal untuk nasabah, kolom disembunyikan |

### Tab 3: `RiwayatAdminFee` (Append-Only Audit Log, Permanen)
| Kolom | Nama Field | Tipe / Keterangan |
| :--- | :--- | :--- |
| A | `id` | Number (ID berurutan untuk dibaca pengurus) |
| B | `persen_lama` | Number (`0` atau kosong untuk baris inisialisasi default awal) |
| C | `persen_baru` | Number (Default awal `2`) |
| D | `catatan` | String (Mis. `"Inisialisasi default 2%"` atau alasan perubahan) |
| E | `diubah_pada` | ISO-8601 Timestamp (Waktu perubahan dilakukan) |
| F | `source_device` | String (Info perangkat yang melakukan perubahan) |
| G | `synced_at` | ISO-8601 Timestamp (Waktu berhasil masuk Sheet) |
| J | `_sync_id` | UUID v4 internal, kolom disembunyikan; kunci deduplikasi |

> ID numerik ditetapkan dari urutan baris saat data pertama kali masuk ke Spreadsheet. UUID tetap disimpan di kolom teknis tersembunyi agar sinkronisasi offline dan deduplikasi lintas perangkat tetap aman. Aplikasi lokal tetap menggunakan UUID sebagai primary key.

---

## 5. Kapasitas & Skalabilitas Jangka Panjang (Puluhan Tahun)
- **Batas Resmi Google Sheets:** Maksimal **20 juta sel** per file Spreadsheet (gabungan semua tab).
- **Estimasi Kapasitas untuk Skema 16 Kolom (`Transaksi`):** Sekitar **1,25 juta baris transaksi** dalam 1 file.
  - Jika Bank Sampah mencatat **50 transaksi per hari** setiap hari ($\approx 18.250$ transaksi/tahun), dalam **30 tahun** baru terpakai sekitar **547.500 baris** (~38% kapasitas).
- **Antisipasi Kinerja (Agar Tetap Cepat Setelah Bertahun-tahun):**
  1. **Incremental Sync:** Aplikasi melacak posisi baris terakhir yang sudah disinkronkan agar tidak memuat ulang puluhan ribu baris lama setiap saat.
  2. **Opsi Arsip / Tutup Buku (Fase 2 jika dibutuhkan):** Saat baris transaksi sudah sangat besar (mis. >50.000 baris), saldo akhir nasabah dapat dibawa sebagai *Saldo Awal* ke file Spreadsheet periode baru sementara file lama tetap aman sebagai arsip di Google Drive.

---

## 6. Struktur Layar Aplikasi (User Flow MVP)

1. **Layar Login & Inisialisasi:**
   - Logo aplikasi + tombol **Masuk dengan Google**.
   - Indikator progres: *Menghubungkan ke Google Drive $\rightarrow$ Menyiapkan / Memuat Database Spreadsheet*.
2. **Beranda (Dashboard):**
   - Ringkasan Total Uang Masuk Bersih Hari Ini, Total Potongan Admin (Kas Admin), Total Penarikan Hari Ini, dan Total Seluruh Saldo Nasabah.
   - Banner status sinkronisasi (Online/Offline + tombol *Sync* + jumlah antrean `PENDING`).
   - Dua tombol aksi utama yang menonjol: **+ Setor Sampah** dan **- Tarik Saldo**.
   - Daftar 5–10 transaksi terbaru.
3. **Form Setor Sampah:**
   - Kolom **Nama Nasabah** dengan autocomplete instan (bisa langsung buat nasabah baru jika nama belum terdaftar).
   - Input langsung **Jumlah (`kg`)** dan **Harga (`Rp`)** (tanpa harga per kg).
   - Kartu rincian otomatis: **Harga Kotor**, **Potongan Admin (`X%`)**, dan **Masuk Saldo Nasabah (Bersih)**.
   - Kolom **Catatan** (opsional) & tombol **Simpan Setoran**.
4. **Form Tarik Saldo:**
   - Kolom **Nama Nasabah** dengan autocomplete instan $\rightarrow$ otomatis tampil kartu **Saldo Saat Ini**.
   - Input **Nominal Tarik** + tombol cepat (*Tarik Semua*) + **Catatan**.
   - Tombol **Simpan Penarikan** & tautan akses ke **History Penarikan (Permanen)**.
5. **History Penarikan (Permanen):**
   - Layar khusus log penarikan berlabel **`Permanen`** dengan banner informasi *"Catatan Penarikan Tidak Dapat Dihapus"*.
   - Pencarian nama/catatan, filter periode (`Semua`, `Hari Ini`, `Minggu Ini`, `Bulan Ini`), kartu **`Total Penarikan Tercatat`**, dan daftar log penarikan baca-saja (`SYNCED`/`PENDING`, tanpa tombol hapus/batal).
6. **Daftar Nasabah & Detail Saldo:**
   - Kolom cari nama nasabah + daftar nasabah beserta saldonya.
   - Klik nasabah $\rightarrow$ detail saldo & seluruh riwayat setor/tarik milik nasabah tersebut (dengan opsi batalkan transaksi **Setor** jika salah input).
7. **Riwayat Transaksi (Tab Khusus):**
   - Daftar lengkap seluruh transaksi Setor & Tarik semua nasabah dari waktu ke waktu.
   - Dilengkapi pencarian nama, filter tipe (`Semua`/`Setor`/`Tarik`), filter rentang tanggal, ringkasan total periode (termasuk total potongan admin), status sync (`SYNCED`/`PENDING`), dan aksi detail/batalkan transaksi **Setor**.
8. **Pengaturan, Potongan Admin & Info Database:**
   - Pengaturan **Persentase Potongan Admin** (default `2%`) + form ubah persentase dengan catatan alasan.
   - Daftar **Riwayat Perubahan Persentase Admin** permanen (bersifat baca-saja, tanpa tombol hapus, tersinkron lintas HP dari Google Sheets).
   - Info akun Google yang sedang login, nama & ID Spreadsheet yang terhubung (beserta tombol salin link / buka di Google Sheets), tombol **Sinkronisasi Penuh**, dan tombol **Keluar (Logout)**.

---

## 7. Batasan & Non-Goals (Di Luar Ruang Lingkup MVP)
Untuk menjaga aplikasi tetap ringan, cepat selesai, dan fokus pada pencatatan uang pengurus, fitur berikut **tidak termasuk** dalam versi MVP ini (dapat dipertimbangkan di Fase 2):
- Pengelolaan master jenis sampah & daftar harga per kategori.
- Login terpisah untuk Nasabah melihat saldo dari HP pribadi masing-masing.
- Pembukuan Kas Internal Bank Sampah di luar potongan admin (penjualan ke pengepul & biaya operasional).
- Cetak struk fisik lewat printer thermal Bluetooth atau kirim struk otomatis ke WhatsApp.
- Dukungan iOS, Web, dan Desktop Windows.

---

## 8. Kriteria Keberhasilan (Acceptance Criteria MVP)
1. Login Google pertama kali di akun baru otomatis membuat Spreadsheet `Database_Bank_Sampah` dengan 3 tab (`Nasabah`, `Transaksi`, `RiwayatAdminFee`) dan entri awal `2%`.
2. Login dengan akun Google yang sama di HP Android ke-2 otomatis terhubung ke Spreadsheet yang sama dan memuat data nasabah, transaksi, persentase admin aktif terbaru, serta seluruh riwayat perubahan persentase admin yang pernah terjadi.
3. Input nama baru saat setoran pertama berhasil tersimpan, dan mengetik 2–3 huruf awal pada setoran berikutnya langsung menampilkan saran nama tersebut.
4. Input langsung jumlah (`kg`) dan harga (`Rp`) tanpa harga per kg menghitung potongan admin (`X%`, pembulatan Rupiah terdekat) dengan benar dan menambahkan saldo bersih ke nasabah.
5. Perubahan persentase admin di Pengaturan menambah baris permanen di tab `RiwayatAdminFee` (tidak dapat dihapus dari aplikasi) dan tidak mengubah hitungan transaksi masa lalu.
6. Tarik saldo memvalidasi batas saldo, mengurangi saldo nasabah dengan akurat, dan mencatat log permanen yang tampil di layar **History Penarikan (Permanen)** tanpa opsi hapus/batal.
7. Halaman Riwayat Transaksi menampilkan daftar transaksi terbaru dengan pencarian nama, filter tipe/tanggal, ringkasan total (termasuk potongan admin), serta indikator status sinkronisasi yang akurat.
8. Aplikasi tetap bisa mencatat Setor dan Tarik dalam kondisi mode pesawat (offline), lalu berhasil mengirim seluruh antrean ke Google Sheets tanpa duplikasi begitu internet aktif kembali.

