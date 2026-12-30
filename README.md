# Bank Sampah Digital

Aplikasi Flutter untuk Android dan Chrome untuk pencatatan transaksi Bank Sampah. UI mengikuti proyek Stitch dengan Material 3, palet emerald dan putih, kartu 16 px, serta navigasi empat tab.

## Menjalankan

Pasang Flutter SDK dan Android SDK. Jalankan `flutter pub get`, lalu:

- Android: pilih perangkat Android di VS Code lalu tekan F5, atau jalankan `flutter run`.
- Chrome: pilih konfigurasi **Bank Sampah Digital (Chrome)** di VS Code, atau jalankan `flutter run -d chrome --web-hostname localhost --web-port 7357`.

Web menyimpan database lokal di IndexedDB browser. Database Android dan Chrome terpisah; gunakan sinkronisasi Google Sheets agar kedua perangkat berbagi data.

Untuk menjalankan tanpa mode debug, pilih **Bank Sampah Digital (Chrome Release)** atau **Bank Sampah Digital (Android Release)** di Run and Debug VS Code. Untuk menghasilkan berkas web, jalankan `flutter build web --release`. Hasilnya berada di `build/web`.

## Sudah dibuat

- Halaman login, dashboard, setor, tarik, nasabah/detail saldo, riwayat transaksi, history penarikan permanen, dan pengaturan admin.
- Penyimpanan transaksi lokal SQLite, saldo dihitung dari ledger aktif, transaksi baru berstatus PENDING, validasi penarikan, dan pembatalan setoran menggunakan status BATAL.
- Potongan admin mendukung persen atau nominal tetap.

## Integrasi Google

Login dan sinkronisasi menggunakan Google Sign-In 7.2.0, Drive API v3, dan Sheets API v4. Saat masuk, aplikasi mencari spreadsheet berdasarkan appProperties lalu membuat Database_Bank_Sampah dengan tab Nasabah, Transaksi, dan RiwayatAdminFee bila belum ada. Antrean lokal memakai UUID untuk deduplikasi; ID yang terlihat di Sheet berupa angka berurutan dan UUID teknis disimpan di kolom tersembunyi. Spreadsheet lama dimigrasikan otomatis pada sinkronisasi pertama setelah aplikasi diperbarui. Impor baris baru memakai cursor lokal, sedangkan status transaksi diperiksa agar pembatalan setor dari HP lain ikut tersinkron.

Untuk mengaktifkan akses Google, siapkan OAuth Android client di Google Cloud untuk application ID `com.example.banksampah_digital` dan SHA-1 build yang dipakai, serta Web client ID yang sama di aplikasi. Aktifkan Google Drive API dan Google Sheets API. Tambahkan `http://localhost` dan `http://localhost:7357` sebagai Authorized JavaScript origins pada Web OAuth client. Untuk hosting, tambahkan origin domain produksi tersebut juga. Jika OAuth consent screen masih berstatus Testing, tambahkan email penguji di Google Auth Platform → Audience → Test users. Gunakan satu akun Google resmi Bank Sampah di seluruh perangkat agar semuanya mengakses spreadsheet yang sama. Setelah login berhasil, pencatatan tetap tersimpan lokal saat offline dan menunggu sinkronisasi; tombol login mode lokal tidak tersedia.

## Membangun APK

Jalankan `flutter pub get` lalu `flutter build apk --release`. Berkas hasil ada di `build/app/outputs/flutter-apk/app-release.apk`. Konfigurasi Android saat ini masih memakai application ID `com.example.banksampah_digital` dan debug signing; sebelum rilis ke Play Store atau distribusi resmi, tetapkan application ID milik Bank Sampah dan konfigurasi release signing yang aman.
