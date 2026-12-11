# Bank Sampah Digital

Aplikasi Flutter Android untuk pencatatan transaksi Bank Sampah. UI mengikuti proyek Stitch dengan Material 3, palet emerald dan putih, kartu 16 px, serta navigasi empat tab.

## Menjalankan

Pasang Flutter SDK dan Android SDK. Karena mesin kerja ini belum memiliki Flutter SDK dan folder platform native belum dihasilkan, dari root proyek jalankan flutter create --platforms=android . satu kali. Setelah itu jalankan flutter pub get dan flutter run.

## Sudah dibuat

- Halaman login, dashboard, setor, tarik, nasabah/detail saldo, riwayat transaksi, history penarikan permanen, dan pengaturan admin.
- Penyimpanan transaksi lokal SQLite, saldo dihitung dari ledger aktif, transaksi baru berstatus PENDING, validasi penarikan, dan pembatalan setoran menggunakan status BATAL.
- Potongan admin mendukung persen atau nominal tetap.

## Integrasi Google

Login dan sinkronisasi menggunakan Google Sign-In 7.2.0, Drive API v3, dan Sheets API v4. Saat masuk, aplikasi mencari spreadsheet berdasarkan appProperties lalu membuat Database_Bank_Sampah dengan tab Nasabah, Transaksi, dan RiwayatAdminFee bila belum ada. Antrean lokal memakai UUID untuk deduplikasi; impor baris baru memakai cursor lokal, sedangkan kolom status transaksi diperiksa agar pembatalan setor dari HP lain ikut tersinkron.

Untuk mengaktifkan akses Google, siapkan OAuth Android client di Google Cloud untuk application ID com.example.banksampah_digital dan SHA-1 debug/release, lalu aktifkan Google Drive API dan Google Sheets API pada proyek tersebut. Source dan APK dapat dibangun tanpa kredensial; tanpa konfigurasi OAuth, aplikasi tetap berjalan dalam mode lokal dan antrean menunggu sync.

## Membangun APK

Flutter 3.50.1 digunakan untuk menghasilkan APK debug. Jalankan flutter pub get lalu flutter build apk --debug. Berkas hasil ada di build/app/outputs/flutter-apk/app-debug.apk.
