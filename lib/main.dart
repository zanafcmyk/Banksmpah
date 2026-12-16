import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import 'google_sheets_sync.dart';
import 'google_sign_in_button.dart';

const googleServerClientId =
    '677573182370-e5qnm6g39jp6n6capslngihi0qcvm5hh.apps.googleusercontent.com';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) databaseFactory = databaseFactoryFfiWeb;
  final store = await Store.open();
  runApp(BankSampahApp(store: store));
}

const green = Color(0xFF047857);
const teal = Color(0xFF0F766E);
const mint = Color(0xFFE6F7F1);
const canvas = Color(0xFFF7FBF9);
const border = Color(0xFFD1EAE0);
const ink = Color(0xFF14241E);
const muted = Color(0xFF576D64);
const red = Color(0xFFB91C1C);

String rupiah(num n) {
  final digits = n.round().abs().toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write('.');
    out.write(digits[i]);
  }
  return 'Rp ${n < 0 ? '-' : ''}$out';
}

String newId() {
  final r = Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class Fee {
  const Fee(this.mode, this.value);
  final String mode;
  final double value;
  int cut(int gross) => mode == 'PERSEN' ? (gross * value / 100).round() : value.round();
  String get label => mode == 'PERSEN' ? '${value.toStringAsFixed(value % 1 == 0 ? 0 : 1)}%' : rupiah(value);
}

class Store {
  Store(this.db);
  final Database db;

  Future<String?> getAppValue(String key) async {
    final rows = await db.query('app_state', where: 'key=?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setAppValue(String key, String value) => db.insert('app_state',
      {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<void> clearLocalRecords({required String spreadsheetId, required String resetGeneration}) async {
    await db.transaction((tx) async {
      await tx.delete('transaksi');
      await tx.delete('nasabah');
      await tx.delete('riwayat_admin');
      await tx.delete('sync_cursor');
      await tx.update('pengaturan', {'mode': 'PERSEN', 'nilai': 2}, where: 'id=1');
      await tx.insert('app_state', {'key': 'reset_generation_$spreadsheetId', 'value': resetGeneration},
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  static Future<Store> open() async {
    final file = kIsWeb ? 'banksampah.db' : path.join(await getDatabasesPath(), 'banksampah.db');
    final db = await openDatabase(file, version: 2, onCreate: (db, _) async {
      await db.execute('CREATE TABLE nasabah(id TEXT PRIMARY KEY,nama TEXT NOT NULL COLLATE NOCASE UNIQUE,created_at TEXT NOT NULL)');
      await db.execute('''CREATE TABLE transaksi(
        id TEXT PRIMARY KEY,tipe TEXT NOT NULL,nasabah_id TEXT NOT NULL,nasabah_nama TEXT NOT NULL,
        jumlah_kg REAL NOT NULL DEFAULT 0,nominal_kotor INTEGER NOT NULL,persen_admin REAL NOT NULL DEFAULT 0,
        potongan_admin INTEGER NOT NULL DEFAULT 0,total_bersih INTEGER NOT NULL,status TEXT NOT NULL DEFAULT 'AKTIF',
        catatan TEXT,tanggal_waktu TEXT NOT NULL,source_device TEXT NOT NULL DEFAULT 'Android',
        sync_status TEXT NOT NULL DEFAULT 'PENDING',synced_at TEXT,saldo_sebelum INTEGER NOT NULL DEFAULT 0,
        saldo_sesudah INTEGER NOT NULL DEFAULT 0)''');
      await db.execute('CREATE TABLE pengaturan(id INTEGER PRIMARY KEY CHECK(id=1),mode TEXT NOT NULL,nilai REAL NOT NULL)');
      await db.execute('''CREATE TABLE riwayat_admin(id TEXT PRIMARY KEY,mode TEXT NOT NULL,mode_lama TEXT NOT NULL,nilai_lama REAL NOT NULL,
        nilai_baru REAL NOT NULL,catatan TEXT,diubah_pada TEXT NOT NULL,sync_status TEXT NOT NULL DEFAULT 'PENDING')''');
      await db.execute('CREATE TABLE sync_cursor(sheet TEXT PRIMARY KEY,row_index INTEGER NOT NULL)');
      await db.execute('CREATE TABLE app_state(key TEXT PRIMARY KEY,value TEXT NOT NULL)');
      await db.insert('pengaturan', {'id': 1, 'mode': 'PERSEN', 'nilai': 2});
      await db.insert('riwayat_admin', {'id': newId(), 'mode': 'PERSEN', 'mode_lama': 'PERSEN', 'nilai_lama': 0,
        'nilai_baru': 2, 'catatan': 'Inisialisasi default 2%', 'diubah_pada': DateTime.now().toIso8601String()});
    }, onUpgrade: (db, oldVersion, newVersion) async {
      if (oldVersion < 2) {
        await db.execute('CREATE TABLE app_state(key TEXT PRIMARY KEY,value TEXT NOT NULL)');
      }
    });
    return Store(db);
  }

  Future<Fee> fee() async {
    final rows = await db.query('pengaturan', where: 'id=1', limit: 1);
    return Fee(rows.first['mode'] as String, (rows.first['nilai'] as num).toDouble());
  }

  Future<List<Map<String, Object?>>> customers() => db.rawQuery('''
    SELECT n.id,n.nama,
    COALESCE(SUM(CASE WHEN t.status='AKTIF' AND t.tipe='SETOR' THEN t.total_bersih
      WHEN t.status='AKTIF' AND t.tipe='TARIK' THEN -t.total_bersih ELSE 0 END),0) saldo,
    COALESCE(SUM(CASE WHEN t.status='AKTIF' AND t.tipe='SETOR' THEN t.total_bersih ELSE 0 END),0) setor,
    COALESCE(SUM(CASE WHEN t.status='AKTIF' AND t.tipe='TARIK' THEN t.total_bersih ELSE 0 END),0) tarik
    FROM nasabah n LEFT JOIN transaksi t ON n.id=t.nasabah_id GROUP BY n.id ORDER BY n.nama
  ''');

  Future<List<Map<String, Object?>>> entries({String? type, String? status}) async {
    final clauses = <String>[];
    final args = <Object?>[];
    if (type != null && type != 'SEMUA') { clauses.add('tipe=?'); args.add(type); }
    if (status != null && status != 'SEMUA') { clauses.add('status=?'); args.add(status); }
    return db.query('transaksi', where: clauses.isEmpty ? null : clauses.join(' AND '),
        whereArgs: args, orderBy: 'tanggal_waktu DESC');
  }

  Future<Map<String, num>> totals() async {
    final now = DateTime.now();
    final day = now.toIso8601String().substring(0, 10);
    final r = (await db.rawQuery('''SELECT
      COALESCE(SUM(CASE WHEN status='AKTIF' AND tipe='SETOR' THEN total_bersih
        WHEN status='AKTIF' AND tipe='TARIK' THEN -total_bersih ELSE 0 END),0) saldo,
      COALESCE(SUM(CASE WHEN status='AKTIF' AND tipe='SETOR' AND substr(tanggal_waktu,1,10)=? THEN total_bersih ELSE 0 END),0) masuk,
      COALESCE(SUM(CASE WHEN status='AKTIF' AND tipe='SETOR' AND substr(tanggal_waktu,1,10)=? THEN potongan_admin ELSE 0 END),0) admin,
      COALESCE(SUM(CASE WHEN status='AKTIF' AND tipe='TARIK' AND substr(tanggal_waktu,1,10)=? THEN total_bersih ELSE 0 END),0) tarik
      FROM transaksi''', [day, day, day])).first;
    return {'saldo': r['saldo'] as num, 'masuk': r['masuk'] as num, 'admin': r['admin'] as num, 'tarik': r['tarik'] as num};
  }

  Future<void> record({required String name, required String type, required int amount,
    double kg = 0, String note = ''}) async {
    final clean = name.trim();
    if (clean.isEmpty || amount < 1) throw Exception('Isi nama dan nominal transaksi.');
    await db.transaction((tx) async {
      var found = await tx.query('nasabah', where: 'nama=?', whereArgs: [clean], limit: 1);
      if (found.isEmpty) {
        await tx.insert('nasabah', {'id': newId(), 'nama': clean, 'created_at': DateTime.now().toIso8601String()});
        found = await tx.query('nasabah', where: 'nama=?', whereArgs: [clean], limit: 1);
      }
      final person = found.first;
      final b = (await tx.rawQuery('''SELECT COALESCE(SUM(CASE
        WHEN status='AKTIF' AND tipe='SETOR' THEN total_bersih
        WHEN status='AKTIF' AND tipe='TARIK' THEN -total_bersih ELSE 0 END),0) saldo
        FROM transaksi WHERE nasabah_id=?''', [person['id']])).first['saldo'] as num;
      final before = b.round();
      final frow = (await tx.query('pengaturan', where: 'id=1', limit: 1)).first;
      final setting = Fee(frow['mode'] as String, (frow['nilai'] as num).toDouble());
      if (type == 'TARIK' && amount > before) throw Exception('Saldo tersedia hanya ${rupiah(before)}.');
      final deduction = type == 'SETOR' ? setting.cut(amount) : 0;
      final net = type == 'SETOR' ? max(0, amount - deduction) : amount;
      await tx.insert('transaksi', {'id': newId(), 'tipe': type, 'nasabah_id': person['id'],
        'nasabah_nama': person['nama'], 'jumlah_kg': type == 'SETOR' ? kg : 0,
        'nominal_kotor': amount, 'persen_admin': type == 'SETOR' && setting.mode == 'PERSEN' ? setting.value : 0,
        'potongan_admin': deduction, 'total_bersih': net, 'status': 'AKTIF',
        'catatan': note.trim(), 'tanggal_waktu': DateTime.now().toIso8601String(),
        'source_device': kIsWeb ? 'Web' : 'Android', 'sync_status': 'PENDING', 'saldo_sebelum': before,
        'saldo_sesudah': type == 'SETOR' ? before + net : before - net});
    });
  }

  Future<void> cancelDeposit(String id) => db.update('transaksi', {'status': 'BATAL', 'sync_status': 'PENDING'},
      where: "id=? AND tipe='SETOR' AND status='AKTIF'", whereArgs: [id]);

  Future<void> setFee(String mode, double value, String note) async {
    if (value < 0 || (mode == 'PERSEN' && value > 100)) throw Exception('Persentase harus 0–100 atau nominal tidak boleh negatif.');
    await db.transaction((tx) async {
      final old = (await tx.query('pengaturan', where: 'id=1', limit: 1)).first;
      await tx.update('pengaturan', {'mode': mode, 'nilai': value}, where: 'id=1');
      await tx.insert('riwayat_admin', {'id': newId(), 'mode': mode, 'mode_lama': old['mode'], 'nilai_lama': old['nilai'],
        'nilai_baru': value, 'catatan': note, 'diubah_pada': DateTime.now().toIso8601String()});
    });
  }

  String _cell(List<Object?> row, int index, [String fallback = '']) =>
      index < row.length ? (row[index]?.toString() ?? fallback) : fallback;

  double _decimal(List<Object?> row, int index) => double.tryParse(_cell(row, index, '0')) ?? 0;
  int _integer(List<Object?> row, int index) => double.tryParse(_cell(row, index, '0'))?.round() ?? 0;

  Future<int> _cursor(String sheet) async {
    final rows = await db.query('sync_cursor', where: 'sheet=?', whereArgs: [sheet], limit: 1);
    return rows.isEmpty ? 1 : (rows.first['row_index'] as num).toInt();
  }

  Future<void> _setCursor(String sheet, int row) => db.insert('sync_cursor',
      {'sheet': sheet, 'row_index': row}, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<int> pendingCount() async {
    final row = (await db.rawQuery('''SELECT
      (SELECT COUNT(*) FROM transaksi WHERE sync_status='PENDING') +
      (SELECT COUNT(*) FROM riwayat_admin WHERE sync_status='PENDING') AS count''')).first;
    return (row['count'] as num).toInt();
  }

  Future<void> sync(GoogleSheetsSync api, String spreadsheetId) async {
    final remoteResetGeneration = await api.resetGeneration(spreadsheetId);
    final resetKey = 'reset_generation_$spreadsheetId';
    final localResetGeneration = await getAppValue(resetKey) ?? '';
    if (remoteResetGeneration.isNotEmpty && remoteResetGeneration != localResetGeneration) {
      await clearLocalRecords(spreadsheetId: spreadsheetId, resetGeneration: remoteResetGeneration);
    }
    final now = DateTime.now().toIso8601String();

    // Numeric sheet IDs are row-based; hidden UUIDs remain the stable sync keys.
    final remoteCustomerRows = await api.values(spreadsheetId, 'Nasabah!A:H');
    final customerNumberByUuid = <String, String>{};
    final customerRepairs = <Map<String, Object?>>[];
    for (var i = 1; i < remoteCustomerRows.length; i++) {
      final uuid = _cell(remoteCustomerRows[i], 7);
      if (uuid.isEmpty) continue;
      final rowNumber = i + 1;
      final parsedId = int.tryParse(_cell(remoteCustomerRows[i], 0));
      final numberId = parsedId == null || parsedId < 1 ? i : parsedId;
      final formattedNumberId = GoogleSheetsSync.formatId(numberId);
      if (parsedId == null || parsedId < 1 || _cell(remoteCustomerRows[i], 0) != formattedNumberId) {
        customerRepairs.add({'range': 'Nasabah!A$rowNumber', 'values': [[formattedNumberId]]});
      }
      if (_cell(remoteCustomerRows[i], 4).isEmpty) {
        customerRepairs.add({'range': 'Nasabah!E$rowNumber:G$rowNumber', 'values': [[
          '=SUMIFS(Transaksi!I:I,Transaksi!C:C,A$rowNumber,Transaksi!B:B,"SETOR",Transaksi!J:J,"AKTIF")',
          '=SUMIFS(Transaksi!I:I,Transaksi!C:C,A$rowNumber,Transaksi!B:B,"TARIK",Transaksi!J:J,"AKTIF")',
          '=E$rowNumber-F$rowNumber',
        ]]});
      }
      customerNumberByUuid[uuid] = formattedNumberId;
    }
    await api.batchUpdateValues(spreadsheetId, customerRepairs, valueInputOption: 'USER_ENTERED');
    final localCustomers = await db.query('nasabah', orderBy: 'created_at');
    final customerAdds = <List<Object?>>[];
    for (final c in localCustomers) {
      final id = c['id'] as String;
      if (customerNumberByUuid.containsKey(id)) continue;
      customerAdds.add([null, c['nama'], c['created_at'], c['created_at'], null, null, null, id]);
    }
    final customerFirstRow = await api.append(spreadsheetId, 'Nasabah!A:H', customerAdds);
    if (customerFirstRow != null) {
      final customerRows = <List<Object?>>[];
      for (var i = 0; i < customerAdds.length; i++) {
        final rowNumber = customerFirstRow + i;
        final numberId = GoogleSheetsSync.formatId(rowNumber - 1);
        final row = customerAdds[i];
        final uuid = row[7] as String;
        customerNumberByUuid[uuid] = numberId;
        customerRows.add([
          numberId, row[1], row[2], row[3],
          '=SUMIFS(Transaksi!I:I,Transaksi!C:C,A$rowNumber,Transaksi!B:B,"SETOR",Transaksi!J:J,"AKTIF")',
          '=SUMIFS(Transaksi!I:I,Transaksi!C:C,A$rowNumber,Transaksi!B:B,"TARIK",Transaksi!J:J,"AKTIF")',
          '=E$rowNumber-F$rowNumber', uuid,
        ]);
      }
      await api.update(spreadsheetId,
        'Nasabah!A$customerFirstRow:H${customerFirstRow + customerRows.length - 1}', customerRows,
        valueInputOption: 'USER_ENTERED');
    }

    final remoteTransactionRows = await api.values(spreadsheetId, 'Transaksi!A:P');
    final transactionRows = <String, int>{};
    final transactionRepairs = <Map<String, Object?>>[];
    for (var i = 1; i < remoteTransactionRows.length; i++) {
      final id = _cell(remoteTransactionRows[i], 14);
      if (id.isEmpty) continue;
      transactionRows[id] = i + 1;
      final numberId = int.tryParse(_cell(remoteTransactionRows[i], 0));
      if (numberId == null || numberId < 1) {
        transactionRepairs.add({'range': 'Transaksi!A${i + 1}', 'values': [[GoogleSheetsSync.formatId(i)]]});
      } else if (_cell(remoteTransactionRows[i], 0) != GoogleSheetsSync.formatId(numberId)) {
        transactionRepairs.add({'range': 'Transaksi!A${i + 1}', 'values': [[GoogleSheetsSync.formatId(numberId)]]});
      }
    }
    await api.batchUpdateValues(spreadsheetId, transactionRepairs);
    final localPending = await db.query('transaksi', where: "sync_status='PENDING'", orderBy: 'tanggal_waktu');
    final transactionAdds = <List<Object?>>[];
    final transactionSyncIds = <String>[];
    for (final t in localPending) {
      final id = t['id'] as String;
      final remoteRow = transactionRows[id];
      if (remoteRow != null) {
        await api.update(spreadsheetId, 'Transaksi!J$remoteRow', [[t['status']]]);
        await api.update(spreadsheetId, 'Transaksi!N$remoteRow', [[now]]);
      } else {
        final customerNumberId = customerNumberByUuid[t['nasabah_id'] as String];
        if (customerNumberId == null) {
          throw Exception('ID nasabah belum tersinkron. Coba sinkronkan ulang.');
        }
        transactionAdds.add([
          null, t['tipe'], customerNumberId, t['nasabah_nama'], t['jumlah_kg'],
          t['nominal_kotor'], t['persen_admin'], t['potongan_admin'],
          t['total_bersih'], t['status'], t['catatan'], t['tanggal_waktu'],
          t['source_device'], now, id, t['nasabah_id'],
        ]);
        transactionSyncIds.add(id);
        continue;
      }
      transactionSyncIds.add(id);
    }
    final transactionFirstRow = await api.append(spreadsheetId, 'Transaksi!A:P', transactionAdds);
    if (transactionFirstRow != null) {
      await api.update(spreadsheetId,
        'Transaksi!A$transactionFirstRow:A${transactionFirstRow + transactionAdds.length - 1}',
        List.generate(transactionAdds.length, (i) => [GoogleSheetsSync.formatId(transactionFirstRow + i - 1)]));
    }
    if (transactionSyncIds.isNotEmpty) {
      final batch = db.batch();
      for (final id in transactionSyncIds) {
        batch.update('transaksi', {'sync_status': 'SYNCED', 'synced_at': now}, where: 'id=?', whereArgs: [id]);
      }
      await batch.commit(noResult: true);
    }

    final remoteFeeRows = await api.values(spreadsheetId, "'${GoogleSheetsSync.feeSheet}'!A:J");
    final remoteFeeIds = remoteFeeRows.map((r) => _cell(r, 9)).toSet();
    final feeRepairs = <Map<String, Object?>>[];
    for (var i = 1; i < remoteFeeRows.length; i++) {
      if (_cell(remoteFeeRows[i], 9).isEmpty) continue;
      final numberId = int.tryParse(_cell(remoteFeeRows[i], 0));
      if (numberId == null || numberId < 1) {
        feeRepairs.add({'range': "'${GoogleSheetsSync.feeSheet}'!A${i + 1}", 'values': [[GoogleSheetsSync.formatId(i)]]});
      } else if (_cell(remoteFeeRows[i], 0) != GoogleSheetsSync.formatId(numberId)) {
        feeRepairs.add({'range': "'${GoogleSheetsSync.feeSheet}'!A${i + 1}", 'values': [[GoogleSheetsSync.formatId(numberId)]]});
      }
    }
    await api.batchUpdateValues(spreadsheetId, feeRepairs);
    final hasInitialFee = remoteFeeRows.any((r) => _cell(r, 5).startsWith('Inisialisasi default'));
    final localFees = await db.query('riwayat_admin', where: "sync_status='PENDING'", orderBy: 'diubah_pada');
    final feeAdds = <List<Object?>>[];
    final feeSyncIds = <String>[];
    for (final f in localFees) {
      final id = f['id'] as String;
      final isDuplicateInitial = _cell([f['catatan']], 0).startsWith('Inisialisasi default') && hasInitialFee;
      if (!remoteFeeIds.contains(id) && !isDuplicateInitial) {
        feeAdds.add([
          null, f['mode_lama'], f['nilai_lama'], f['mode'], f['nilai_baru'],
          f['catatan'], f['diubah_pada'], kIsWeb ? 'Web' : 'Android', now, id,
        ]);
      }
      feeSyncIds.add(id);
    }
    final feeFirstRow = await api.append(spreadsheetId, "'${GoogleSheetsSync.feeSheet}'!A:J", feeAdds);
    if (feeFirstRow != null) {
      await api.update(spreadsheetId,
        "'${GoogleSheetsSync.feeSheet}'!A$feeFirstRow:A${feeFirstRow + feeAdds.length - 1}",
        List.generate(feeAdds.length, (i) => [GoogleSheetsSync.formatId(feeFirstRow + i - 1)]));
    }
    if (feeSyncIds.isNotEmpty) {
      final batch = db.batch();
      for (final id in feeSyncIds) {
        batch.update('riwayat_admin', {'sync_status': 'SYNCED'}, where: 'id=?', whereArgs: [id]);
      }
      await batch.commit(noResult: true);
    }

    // Pull only rows added since this device's last successful import.
    final customerCursor = await _cursor('Nasabah');
    final customerDelta = await api.values(spreadsheetId, 'Nasabah!A${customerCursor + 1}:H');
    for (final row in customerDelta) {
      if (_cell(row, 7).isEmpty || _cell(row, 1).isEmpty) continue;
      await db.insert('nasabah', {
        'id': _cell(row, 7), 'nama': _cell(row, 1), 'created_at': _cell(row, 2, now),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    if (customerDelta.isNotEmpty) await _setCursor('Nasabah', customerCursor + customerDelta.length);

    final transactionCursor = await _cursor('Transaksi');
    final transactionDelta = await api.values(spreadsheetId,
        'Transaksi!A${transactionCursor + 1}:P');
    for (final row in transactionDelta) {
      if (_cell(row, 14).isEmpty || _cell(row, 1).isEmpty) continue;
      await db.insert('transaksi', {
        'id': _cell(row, 14), 'tipe': _cell(row, 1), 'nasabah_id': _cell(row, 15),
        'nasabah_nama': _cell(row, 3), 'jumlah_kg': _decimal(row, 4),
        'nominal_kotor': _integer(row, 5), 'persen_admin': _decimal(row, 6),
        'potongan_admin': _integer(row, 7), 'total_bersih': _integer(row, 8),
        'status': _cell(row, 9, 'AKTIF'), 'catatan': _cell(row, 10),
        'tanggal_waktu': _cell(row, 11, now), 'source_device': _cell(row, 12, 'Android'),
        'sync_status': 'SYNCED', 'synced_at': _cell(row, 13, now),
        'saldo_sebelum': 0, 'saldo_sesudah': 0,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    if (transactionDelta.isNotEmpty) await _setCursor('Transaksi', transactionCursor + transactionDelta.length);

    // Status is the only mutable transaction field. Read its slim columns so
    // a cancellation from another phone is reflected on this one.
    final remoteIds = await api.values(spreadsheetId, 'Transaksi!O:O');
    final remoteStatuses = await api.values(spreadsheetId, 'Transaksi!J:J');
    for (var i = 1; i < remoteIds.length && i < remoteStatuses.length; i++) {
      final id = _cell(remoteIds[i], 0);
      if (id.isEmpty) continue;
      final status = _cell(remoteStatuses[i], 0, 'AKTIF');
      if (status == 'BATAL') {
        await db.update('transaksi', {'status': 'BATAL'},
          where: "id=? AND sync_status='SYNCED'", whereArgs: [id]);
      }
    }

    final feeCursor = await _cursor('RiwayatAdminFee');
    final feeDelta = await api.values(spreadsheetId,
        "'${GoogleSheetsSync.feeSheet}'!A${feeCursor + 1}:J");
    for (final row in feeDelta) {
      if (_cell(row, 9).isEmpty) continue;
      await db.insert('riwayat_admin', {
        'id': _cell(row, 9), 'mode_lama': _cell(row, 1, 'PERSEN'),
        'nilai_lama': _decimal(row, 2), 'mode': _cell(row, 3, 'PERSEN'),
        'nilai_baru': _decimal(row, 4), 'catatan': _cell(row, 5),
        'diubah_pada': _cell(row, 6, now), 'sync_status': 'SYNCED',
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    if (feeDelta.isNotEmpty) await _setCursor('RiwayatAdminFee', feeCursor + feeDelta.length);

    final newestFee = await db.query('riwayat_admin', orderBy: 'diubah_pada DESC', limit: 1);
    if (newestFee.isNotEmpty) {
      final f = newestFee.first;
      await db.update('pengaturan', {'mode': f['mode'], 'nilai': f['nilai_baru']}, where: 'id=1');
    }
  }
}

class BankSampahApp extends StatefulWidget {
  const BankSampahApp({super.key, required this.store});
  final Store store;
  @override State<BankSampahApp> createState() => _BankSampahAppState();
}
class _BankSampahAppState extends State<BankSampahApp> {
  bool entered = false;
  bool googleInitialized = false;
  String? googleInitializationError;
  String account = '';
  GoogleSignInAccount? googleAccount;
  GoogleSheetsSync? sheets;
  String? spreadsheetId, spreadsheetUrl;
  bool loginFlowRunning = false;
  final messengerKey = GlobalKey<ScaffoldMessengerState>();
  final google = GoogleSignIn.instance;
  late final Future<void> googleReady;
  @override void initState() {
    super.initState();
    googleReady = initializeGoogle();
  }
  Future<void> initializeGoogle() async {
    try {
      await google.initialize(
        clientId: kIsWeb ? googleServerClientId : null,
        serverClientId: kIsWeb ? null : googleServerClientId,
      );
      google.authenticationEvents.listen((event) {
        if (event is GoogleSignInAuthenticationEventSignIn) {
          unawaited(_activateUser(event.user, restored: true));
        }
      }, onError: (Object error) {
          if (mounted) {
            messengerKey.currentState?.showSnackBar(
            SnackBar(content: Text('Login Google gagal: $error')),
          );
          }
      });
      if (mounted) setState(() => googleInitialized = true);
      final lightweight = google.attemptLightweightAuthentication();
      if (lightweight != null) {
        final user = await lightweight;
        if (user != null) await _activateUser(user, restored: true);
      }
    } catch (e) {
      googleInitializationError = e.toString();
      if (mounted) setState(() {});
    }
  }
  Future<void> login() async {
    try {
      await googleReady;
      final user = await google.authenticate();
      await _activateUser(user);
    } catch (e) {
      if (mounted) messengerKey.currentState?.showSnackBar(SnackBar(content: Text('Login Google belum dikonfigurasi: $e')));
    }
  }

  Future<void> _activateUser(GoogleSignInAccount user, {bool restored = false}) async {
    if (loginFlowRunning) return;
    loginFlowRunning = true;
    GoogleSheetsSync? client;
    SpreadsheetInfo? info;
    String? setupError;
    try {
      final authorization = await user.authorizationClient.authorizeScopes(
        const ['https://www.googleapis.com/auth/drive.file']);
      client = GoogleSheetsSync(authorization.accessToken);
      final preferredId = await widget.store.getAppValue('spreadsheet_id');
      info = await client.ensureDatabase(preferredId: preferredId);
      await widget.store.setAppValue('spreadsheet_id', info.id);
      await widget.store.sync(client, info.id);
    } catch (e) {
      setupError = e.toString();
      client?.close();
      client = null;
      if (!restored) {
        loginFlowRunning = false;
        rethrow;
      }
    }
    if (mounted) {
      setState(() {
        account = user.email;
        googleAccount = user;
        entered = true;
        sheets = client;
        spreadsheetId = info?.id;
        spreadsheetUrl = info?.url;
      });
      if (setupError != null) {
        messengerKey.currentState?.showSnackBar(SnackBar(
          content: Text('Sesi Google dipulihkan, tetapi sinkronisasi perlu izin ulang: $setupError')));
      }
    }
    loginFlowRunning = false;
  }
  Future<void> syncNow() async {
    final user = googleAccount;
    if (user == null) throw Exception('Masuk dengan Google untuk menyinkronkan data.');
    final authorization = await user.authorizationClient.authorizeScopes(
      const ['https://www.googleapis.com/auth/drive.file']);
    final client = GoogleSheetsSync(authorization.accessToken);
    try {
      final preferredId = await widget.store.getAppValue('spreadsheet_id');
      final info = await client.ensureDatabase(preferredId: preferredId);
      await widget.store.sync(client, info.id);
      await widget.store.setAppValue('spreadsheet_id', info.id);
      final oldClient = sheets;
      sheets = client;
      oldClient?.close();
      if (mounted) setState(() { spreadsheetId = info.id; spreadsheetUrl = info.url; });
    } catch (_) {
      client.close();
      rethrow;
    }
  }
  Future<void> clearAllData() async {
    final user = googleAccount;
    if (user == null) throw Exception('Akun Google belum tersambung.');
    final authorization = await user.authorizationClient.authorizeScopes(
      const ['https://www.googleapis.com/auth/drive.file']);
    final client = GoogleSheetsSync(authorization.accessToken);
    try {
      final preferredId = await widget.store.getAppValue('spreadsheet_id');
      final info = await client.ensureDatabase(preferredId: preferredId);
      final generation = await client.clearAllData(info.id);
      await widget.store.clearLocalRecords(spreadsheetId: info.id, resetGeneration: generation);
      await widget.store.setAppValue('spreadsheet_id', info.id);
      final oldClient = sheets;
      sheets = client;
      oldClient?.close();
      if (mounted) setState(() { spreadsheetId = info.id; spreadsheetUrl = info.url; });
    } catch (_) {
      client.close();
      rethrow;
    }
  }
  Future<void> logout() async {
    await google.signOut();
    sheets?.close();
    if (mounted) {
      setState(() {
      account = ''; entered = false; googleAccount = null; sheets = null; spreadsheetId = null; spreadsheetUrl = null;
    });
    }
  }
  @override Widget build(BuildContext context) => MaterialApp(
    title: 'Bank Sampah Digital', debugShowCheckedModeBanner: false, scaffoldMessengerKey: messengerKey,
    theme: ThemeData(useMaterial3: true, scaffoldBackgroundColor: canvas,
      colorScheme: ColorScheme.fromSeed(seedColor: green, primary: green, secondary: teal),
      appBarTheme: const AppBarTheme(backgroundColor: canvas, foregroundColor: ink),
      cardTheme: CardThemeData(color: Colors.white, elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: border))),
      inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: border)))),
    home: entered ? Shell(store: widget.store, email: account, sheets: sheets, spreadsheetId: spreadsheetId,
      spreadsheetUrl: spreadsheetUrl, onSync: syncNow, onClearAll: clearAllData, onLogout: logout)
      : Login(onLogin: login, googleReady: googleInitialized, googleError: googleInitializationError),
  );
}

class Login extends StatelessWidget {
  const Login({super.key, required this.onLogin, required this.googleReady, this.googleError});
  final VoidCallback onLogin;
  final bool googleReady;
  final String? googleError;
  @override Widget build(BuildContext context) => Scaffold(body: SafeArea(child: Center(
    child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: Image.asset('assets/images/bank_sampah_logo.png', width: 104, height: 104, fit: BoxFit.contain)),
        const SizedBox(height: 30),
        const Text('Bank Sampah Digital', textAlign: TextAlign.center,
          style: TextStyle(fontSize: 30, height: 1.15, fontWeight: FontWeight.w800, color: ink)),
        const SizedBox(height: 24),
        Card(child: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Masuk Akun Pengurus', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: ink)),
          const SizedBox(height: 20), SizedBox(width: double.infinity, height: 54,
            child: kIsWeb
              ? googleReady ? buildGoogleSignInWebButton()
                : googleError == null ? const Center(child: CircularProgressIndicator())
                : Center(child: Text('Login Google tidak siap: $googleError', textAlign: TextAlign.center))
              : FilledButton.icon(
              onPressed: onLogin, icon: const Icon(Icons.login), label: const Text('Masuk dengan Google'))),
        ]))),
      ]),
    )),
  )));
}

class Shell extends StatefulWidget {
  const Shell({super.key, required this.store, required this.email, required this.sheets,
    required this.spreadsheetId, required this.spreadsheetUrl, required this.onSync,
    required this.onClearAll, required this.onLogout});
  final Store store; final String email; final GoogleSheetsSync? sheets;
  final String? spreadsheetId, spreadsheetUrl; final Future<void> Function() onSync;
  final Future<void> Function() onClearAll;
  final VoidCallback onLogout;
  @override State<Shell> createState() => _ShellState();
}
class _ShellState extends State<Shell> {
  int selected = 0, revision = 0;
  void changed() => setState(() => revision++);
  @override Widget build(BuildContext context) {
    final pages = [Dashboard(store: widget.store, email: widget.email, sheets: widget.sheets,
        onSync: widget.onSync, key: ValueKey('h$revision')),
      Customers(store: widget.store, changed: changed, key: ValueKey('c$revision')),
      History(store: widget.store, changed: changed, key: ValueKey('r$revision')),
      Settings(store: widget.store, email: widget.email, sheets: widget.sheets,
        spreadsheetId: widget.spreadsheetId, spreadsheetUrl: widget.spreadsheetUrl,
        onSync: widget.onSync, onClearAll: widget.onClearAll, changed: changed,
        onLogout: widget.onLogout, key: ValueKey('s$revision'))];
    return Scaffold(body: IndexedStack(index: selected, children: pages),
      bottomNavigationBar: NavigationBar(selectedIndex: selected, onDestinationSelected: (i) => setState(() => selected = i),
        destinations: const [NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Beranda'),
          NavigationDestination(icon: Icon(Icons.groups_outlined), label: 'Nasabah'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'Riwayat'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Pengaturan')]),
      floatingActionButton: selected == 0 ? FloatingActionButton.extended(backgroundColor: green, foregroundColor: Colors.white,
        onPressed: () => openForm(context, widget.store, 'SETOR', changed), icon: const Icon(Icons.add), label: const Text('Setor Sampah')) : null);
  }
}

Future<void> openForm(BuildContext context, Store store, String type, VoidCallback changed) async {
  await Navigator.push(context, MaterialPageRoute(builder: (_) => EntryForm(store: store, type: type, changed: changed)));
  changed();
}

class Dashboard extends StatefulWidget {
  const Dashboard({super.key, required this.store, required this.email, required this.sheets, required this.onSync});
  final Store store; final String email; final GoogleSheetsSync? sheets; final Future<void> Function() onSync;
  @override State<Dashboard> createState() => _DashboardState();
}
class _DashboardState extends State<Dashboard> {
  bool syncing = false;
  Future<Map<String, Object?>> load() async => {
    'sum': await widget.store.totals(), 'entries': await widget.store.entries(),
    'pending': await widget.store.pendingCount(),
  };
  Future<void> syncNow() async {
    setState(() => syncing = true);
    try {
      await widget.onSync();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Data berhasil disinkronkan.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
    if (mounted) setState(() => syncing = false);
  }
  @override Widget build(BuildContext context) => FutureBuilder<Map<String, Object?>>(
    future: load(), builder: (context, snap) {
      final total = (snap.data?['sum'] as Map<String, num>?) ?? {};
      final entries = (snap.data?['entries'] as List<Map<String, Object?>>?) ?? [];
      final pending = (snap.data?['pending'] as int?) ?? 0;
      return SafeArea(child: RefreshIndicator(onRefresh: () async => setState(() {}),
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          Row(children: [Image.asset('assets/images/bank_sampah_logo.png', width: 32, height: 32), const SizedBox(width: 8),
            const Expanded(child: Text('Bank Sampah Digital', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: ink))),
            IconButton(onPressed: syncing ? null : syncNow, icon: syncing ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.sync, color: teal), tooltip: 'Sinkronkan sekarang')]),
          Text(widget.email, style: const TextStyle(color: muted, fontSize: 12)),
          const SizedBox(height: 7),
          Align(alignment: Alignment.centerLeft, child: Chip(
            avatar: Icon(widget.sheets == null ? Icons.cloud_off_outlined : Icons.cloud_done_outlined, size: 17,
              color: widget.sheets == null ? muted : green),
            label: Text(widget.sheets == null ? 'Mode lokal • $pending menunggu sync' : 'Google Drive • $pending menunggu sync'),
            backgroundColor: widget.sheets == null ? Colors.white : mint, side: const BorderSide(color: border))),
          const SizedBox(height: 12),
          Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [green, Color(0xFF06825F), teal]),
            borderRadius: BorderRadius.circular(22)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('TOTAL SELURUH SALDO NASABAH', style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8), Text(rupiah(total['saldo'] ?? 0), style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800)),
              const SizedBox(height: 22), Row(children: [
                metric('Setor bersih hari ini', rupiah(total['masuk'] ?? 0)),
                metric('Potongan admin', rupiah(total['admin'] ?? 0)),
                metric('Penarikan hari ini', rupiah(total['tarik'] ?? 0)),
              ]),
          ])),
          const SizedBox(height: 12), Row(children: [
            Expanded(child: SizedBox(height: 52, child: FilledButton.icon(onPressed: () => openForm(context, widget.store, 'SETOR', () => setState(() {})), icon: const Icon(Icons.add), label: const Text('Setor Sampah')))),
            const SizedBox(width: 10), Expanded(child: SizedBox(height: 52,
              child: OutlinedButton.icon(style: OutlinedButton.styleFrom(backgroundColor: mint, foregroundColor: teal),
                onPressed: () => openForm(context, widget.store, 'TARIK', () => setState(() {})), icon: const Icon(Icons.south_west), label: const Text('Tarik Saldo')))),
          ]),
          const Padding(padding: EdgeInsets.fromLTRB(0, 20, 0, 8), child: Text('Transaksi Terbaru', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: ink))),
          if (entries.isEmpty) const Empty(icon: Icons.receipt_long_outlined, title: 'Belum ada transaksi', detail: 'Catatan setor dan tarik akan tampil di sini.')
          else ...entries.take(8).map((e) => EntryCard(row: e, onTap: () => details(context, widget.store, e, () => setState(() {})))),
        ])));
    });
  Widget metric(String label, String value) => Expanded(child: Padding(padding: const EdgeInsets.only(right: 5),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: const TextStyle(color: Colors.white70, fontSize: 10)),
      const SizedBox(height: 4), Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700))])));
}

class EntryForm extends StatefulWidget {
  const EntryForm({super.key, required this.store, required this.type, required this.changed});
  final Store store; final String type; final VoidCallback changed;
  @override State<EntryForm> createState() => _EntryFormState();
}
class _EntryFormState extends State<EntryForm> {
  final name = TextEditingController(), kg = TextEditingController(), amount = TextEditingController(), note = TextEditingController();
  List<Map<String, Object?>> people = []; Map<String, Object?>? selected; Fee fee = const Fee('PERSEN', 2); bool busy = false;
  @override void initState() { super.initState(); load(); name.addListener(refresh); amount.addListener(refresh); kg.addListener(refresh); }
  void refresh() { if (mounted) setState(() {}); }
  Future<void> load() async { people = await widget.store.customers(); fee = await widget.store.fee(); if (mounted) setState(() {}); }
  int get amountValue => int.tryParse(amount.text.replaceAll(RegExp('[^0-9]'), '')) ?? 0;
  @override void dispose() { name.dispose(); kg.dispose(); amount.dispose(); note.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) {
    final deposit = widget.type == 'SETOR';
    final matches = name.text.isEmpty ? <Map<String, Object?>>[] : people.where((p) => (p['nama'] as String).toLowerCase().contains(name.text.toLowerCase())).take(4).toList();
    final cut = deposit ? fee.cut(amountValue) : 0;
    final balance = (selected?['saldo'] as num?)?.round() ?? 0;
    return Scaffold(appBar: AppBar(title: Text(deposit ? 'Form Setor Sampah' : 'Form Tarik Saldo'),
      actions: deposit ? null : [TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => Withdrawals(store: widget.store))), child: const Text('History'))]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const FieldLabel('Nama Nasabah'), TextField(controller: name, decoration: const InputDecoration(prefixIcon: Icon(Icons.person_search), hintText: 'Ketik nama nasabah...')),
        ...matches.map((p) => ListTile(dense: true, leading: const CircleAvatar(backgroundColor: mint, child: Icon(Icons.person, color: green)),
          title: Text(p['nama'] as String), subtitle: Text('Saldo: ${rupiah(p['saldo'] as num)}'),
          onTap: () => setState(() { selected = p; name.text = p['nama'] as String; }))),
        if (deposit && name.text.isNotEmpty && matches.isEmpty) ListTile(leading: const Icon(Icons.person_add, color: green), title: Text('+ Tambah nasabah baru: ${name.text}')),
        if (!deposit && selected != null) Card(color: mint, child: ListTile(title: const Text('Saldo Tersedia', style: TextStyle(color: teal)),
          subtitle: Text(rupiah(balance), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: teal)),
          trailing: TextButton(onPressed: () => amount.text = balance.toString(), child: const Text('Tarik Semua')))),
        if (deposit) ...[
          const FieldLabel('Jumlah Sampah (kg)'), TextField(controller: kg, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(hintText: 'Contoh: 2,5', suffixText: 'kg')),
          const FieldLabel('Harga (Rp)'), TextField(controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(prefixText: 'Rp ', hintText: 'Nominal kotor')),
          Card(color: mint, child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [
            const Align(alignment: Alignment.centerLeft, child: Text('Rincian Otomatis', style: TextStyle(fontWeight: FontWeight.w800, color: teal))),
            const SizedBox(height: 12), line('Harga Kotor', rupiah(amountValue)),
            line('Potongan Admin (${fee.label})', '- ${rupiah(cut)}'),
            const Divider(), line('Masuk Saldo Nasabah (Bersih)', rupiah(max(0, amountValue-cut)), color: green, bold: true),
          ]))),
        ] else ...[
          const FieldLabel('Nominal Penarikan (Rp)'), TextField(controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(prefixText: 'Rp ', hintText: 'Nominal penarikan')),
          if (amountValue > balance) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Nominal melebihi saldo ${rupiah(balance)}', style: const TextStyle(color: red))),
        ],
        const FieldLabel('Catatan (Opsional)'), TextField(controller: note, minLines: 2, maxLines: 3, decoration: const InputDecoration(hintText: 'Tulis catatan transaksi')),
        const SizedBox(height: 18), SizedBox(height: 54, child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: deposit ? green : teal),
          onPressed: busy || amountValue < 1 || name.text.trim().isEmpty || (!deposit && (selected == null || amountValue > balance)) ? null : save,
          child: busy ? const CircularProgressIndicator() : Text(deposit ? 'Simpan Setoran' : 'Simpan Penarikan'))),
        if (!deposit) const Padding(padding: EdgeInsets.only(top: 12), child: PermanentNote()),
      ]));
  }
  Future<void> save() async {
    final isDeposit = widget.type == 'SETOR';
    final quantity = double.tryParse(kg.text.replaceAll(',', '.')) ?? 0;
    if (isDeposit && quantity <= 0) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Isi jumlah sampah dengan benar.'))); return; }
    setState(() => busy = true);
    try { await widget.store.record(name: name.text, type: widget.type, amount: amountValue, kg: quantity, note: note.text);
      widget.changed(); if (mounted) Navigator.pop(context);
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
    if (mounted) setState(() => busy = false);
  }
}

class Customers extends StatefulWidget {
  const Customers({super.key, required this.store, required this.changed});
  final Store store; final VoidCallback changed;
  @override State<Customers> createState() => _CustomersState();
}
class _CustomersState extends State<Customers> {
  String query = '';
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Nasabah')), body: FutureBuilder<List<Map<String, Object?>>>(
    future: widget.store.customers(), builder: (context, snap) {
      final list = (snap.data ?? []).where((p) => (p['nama'] as String).toLowerCase().contains(query.toLowerCase())).toList();
      final sum = list.fold<num>(0, (a, p) => a + (p['saldo'] as num));
      return ListView(padding: const EdgeInsets.all(16), children: [
        TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Cari nama nasabah'), onChanged: (v) => setState(() => query = v)),
        Card(color: mint, child: ListTile(title: const Text('Total Saldo', style: TextStyle(color: teal)), subtitle: Text(rupiah(sum), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: teal)))),
        if (list.isEmpty) const Empty(icon: Icons.groups_outlined, title: 'Belum ada nasabah', detail: 'Nasabah akan tercatat setelah setoran pertama.')
        else ...list.map((p) { final initials = (p['nama'] as String).split(' ').take(2).map((s) => s.isEmpty ? '' : s[0]).join().toUpperCase();
          return Card(child: ListTile(leading: CircleAvatar(backgroundColor: mint, foregroundColor: green, child: Text(initials)),
            title: Text(p['nama'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('Setor ${rupiah(p['setor'] as num)} • Tarik ${rupiah(p['tarik'] as num)}'),
            trailing: Text(rupiah(p['saldo'] as num), style: const TextStyle(color: green, fontWeight: FontWeight.w800)),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerDetail(store: widget.store, person: p, changed: widget.changed))))); }),
      ]);
    }));
}

class CustomerDetail extends StatelessWidget {
  const CustomerDetail({super.key, required this.store, required this.person, required this.changed});
  final Store store; final Map<String, Object?> person; final VoidCallback changed;
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(person['nama'] as String)),
    body: FutureBuilder<List<Map<String, Object?>>>(future: store.entries(), builder: (context, snap) {
      final rows = (snap.data ?? []).where((r) => r['nasabah_id'] == person['id']).toList();
      return ListView(padding: const EdgeInsets.all(16), children: [
        Card(color: mint, child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Saldo Saat Ini', style: TextStyle(color: teal)), Text(rupiah(person['saldo'] as num), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: teal)),
          line('Total setor bersih', rupiah(person['setor'] as num)), line('Total tarik', rupiah(person['tarik'] as num)),
        ]))),
        const FieldLabel('Riwayat Transaksi'),
        if (rows.isEmpty) const Empty(icon: Icons.receipt_long, title: 'Belum ada transaksi', detail: 'Riwayat nasabah tampil di sini.')
        else ...rows.map((r) => EntryCard(row: r, onTap: () => details(context, store, r, changed))),
      ]);
    }));
}

class History extends StatefulWidget {
  const History({super.key, required this.store, required this.changed});
  final Store store; final VoidCallback changed;
  @override State<History> createState() => _HistoryState();
}
class _HistoryState extends State<History> {
  String type = 'SEMUA', status = 'AKTIF', period = 'Semua', query = '';
  bool inPeriod(Map<String, Object?> r) {
    final d = DateTime.tryParse(r['tanggal_waktu'] as String) ?? DateTime.now();
    final n = DateTime.now();
    if (period == 'Hari Ini') return d.year == n.year && d.month == n.month && d.day == n.day;
    if (period == 'Bulan Ini') return d.year == n.year && d.month == n.month;
    if (period == 'Minggu Ini') return n.difference(d).inDays < 7;
    return true;
  }
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Riwayat Transaksi')),
    body: FutureBuilder<List<Map<String, Object?>>>(future: widget.store.entries(type: type, status: status),
      builder: (context, snap) {
        final rows = (snap.data ?? []).where(inPeriod).where((r) => (r['nasabah_nama'] as String).toLowerCase().contains(query.toLowerCase()) ||
            ((r['catatan'] as String?) ?? '').toLowerCase().contains(query.toLowerCase())).toList();
        final kg = rows.where((r) => r['tipe'] == 'SETOR' && r['status'] == 'AKTIF').fold<double>(0, (a, r) => a + (r['jumlah_kg'] as num).toDouble());
        int sum(String type, String field) => rows.where((r) => r['tipe'] == type && r['status'] == 'AKTIF').fold<int>(0, (a, r) => a + (r[field] as num).round());
        return ListView(padding: const EdgeInsets.all(16), children: [
          TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Cari nama atau catatan'), onChanged: (v) => setState(() => query = v)),
          chips(['SEMUA', 'SETOR', 'TARIK'], type, (v) => setState(() => type = v), {'SEMUA':'Semua','SETOR':'Setor','TARIK':'Tarik'}),
          chips(['Semua','Hari Ini','Minggu Ini','Bulan Ini'], period, (v) => setState(() => period = v)),
          chips(['AKTIF','BATAL','SEMUA'], status, (v) => setState(() => status = v), {'AKTIF':'Aktif','BATAL':'Batal','SEMUA':'Semua status'}),
          Card(color: mint, child: Padding(padding: const EdgeInsets.all(14), child: Column(children: [
            line('Total berat', '${kg.toStringAsFixed(1)} kg'), line('Setor bersih', rupiah(sum('SETOR', 'total_bersih'))),
            line('Potongan admin', rupiah(sum('SETOR', 'potongan_admin'))), line('Total penarikan', rupiah(sum('TARIK', 'total_bersih'))),
          ]))),
          if (rows.isEmpty) const Empty(icon: Icons.receipt_long, title: 'Transaksi tidak ditemukan', detail: 'Coba ubah pencarian atau filter.')
          else ...rows.map((r) => EntryCard(row: r, onTap: () => details(context, widget.store, r, widget.changed))),
        ]);
      }));
}

class Withdrawals extends StatefulWidget {
  const Withdrawals({super.key, required this.store});
  final Store store;
  @override State<Withdrawals> createState() => _WithdrawalsState();
}
class _WithdrawalsState extends State<Withdrawals> {
  String query = '', period = 'Semua';
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('History Penarikan'),
    actions: const [Padding(padding: EdgeInsets.only(right: 16), child: Center(child: Text('Permanen', style: TextStyle(color: teal, fontWeight: FontWeight.w700))))]),
    body: FutureBuilder<List<Map<String, Object?>>>(future: widget.store.entries(type: 'TARIK'), builder: (context, snap) {
      final now = DateTime.now();
      final rows = (snap.data ?? []).where((r) {
        final d = DateTime.tryParse(r['tanggal_waktu'] as String) ?? now;
        final time = period == 'Hari Ini' ? d.year == now.year && d.month == now.month && d.day == now.day :
            period == 'Bulan Ini' ? d.year == now.year && d.month == now.month :
            period == 'Minggu Ini' ? now.difference(d).inDays < 7 : true;
        return time && ((r['nasabah_nama'] as String).toLowerCase().contains(query.toLowerCase()) ||
          ((r['catatan'] as String?) ?? '').toLowerCase().contains(query.toLowerCase()));
      }).toList();
      final total = rows.fold<int>(0, (a, r) => a + (r['total_bersih'] as num).round());
      return ListView(padding: const EdgeInsets.all(16), children: [
        const PermanentNote(), const SizedBox(height: 12),
        TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Cari nama atau catatan'), onChanged: (v) => setState(() => query = v)),
        chips(['Semua','Hari Ini','Minggu Ini','Bulan Ini'], period, (v) => setState(() => period = v)),
        Card(color: mint, child: ListTile(title: const Text('Total Penarikan Tercatat', style: TextStyle(color: teal)),
          subtitle: Text(rupiah(total), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: teal)), trailing: Text('${rows.length} transaksi'))),
        if (rows.isEmpty) const Empty(icon: Icons.lock_outline, title: 'Belum ada penarikan', detail: 'Catatan penarikan akan tersimpan di sini.')
        else ...rows.map((r) => EntryCard(row: r, permanent: true, onTap: () => details(context, widget.store, r, () => setState(() {})))),
      ]);
    }));
}

class Settings extends StatefulWidget {
  const Settings({super.key, required this.store, required this.email, required this.sheets,
    required this.spreadsheetId, required this.spreadsheetUrl, required this.onSync,
    required this.onClearAll, required this.changed, required this.onLogout});
  final Store store; final String email; final GoogleSheetsSync? sheets;
  final String? spreadsheetId, spreadsheetUrl; final Future<void> Function() onSync;
  final Future<void> Function() onClearAll;
  final VoidCallback changed, onLogout;
  @override State<Settings> createState() => _SettingsState();
}
class _SettingsState extends State<Settings> {
  String mode = 'PERSEN'; Fee current = const Fee('PERSEN', 2);
  final value = TextEditingController(text: '2'), note = TextEditingController();
  bool busy = false, syncing = false;
  @override void initState() { super.initState(); load(); }
  Future<void> load() async { current = await widget.store.fee(); mode = current.mode; value.text = current.value.toString(); if (mounted) setState(() {}); }
  @override void dispose() { value.dispose(); note.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Pengaturan')), body: ListView(padding: const EdgeInsets.all(16), children: [
    const Text('Potongan Admin', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: ink)),
    Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Aktif saat ini: ${current.label}', style: const TextStyle(color: teal, fontWeight: FontWeight.w700)),
      const SizedBox(height: 14), SegmentedButton<String>(segments: const [ButtonSegment(value: 'PERSEN', label: Text('Persen (%)')), ButtonSegment(value: 'TUNAI', label: Text('Tunai (Rp)'))],
        selected: {mode}, onSelectionChanged: (v) => setState(() => mode = v.first)),
      const SizedBox(height: 12), TextField(controller: value, keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: mode == 'PERSEN' ? 'Persentase admin' : 'Potongan tetap', suffixText: mode == 'PERSEN' ? '%' : 'Rp')),
      const SizedBox(height: 10), TextField(controller: note, decoration: const InputDecoration(labelText: 'Catatan alasan (opsional)')),
      const Padding(padding: EdgeInsets.only(top: 8), child: Text('Hanya berlaku untuk transaksi setoran baru.', style: TextStyle(color: muted, fontSize: 12))),
      const SizedBox(height: 12), SizedBox(width: double.infinity, child: FilledButton(onPressed: busy ? null : save, child: busy ? const CircularProgressIndicator() : const Text('Simpan Perubahan'))),
    ]))),
    const FieldLabel('Riwayat Perubahan Potongan Admin (Permanen)'),
    FutureBuilder<List<Map<String, Object?>>>(future: widget.store.db.query('riwayat_admin', orderBy: 'diubah_pada DESC'),
      builder: (context, snap) => Column(children: (snap.data ?? []).map((r) => Card(child: ListTile(leading: const Icon(Icons.history, color: teal),
        title: Text('${r['nilai_lama']}${r['mode_lama'] == 'PERSEN' ? '%' : ' Rp'} → ${r['nilai_baru']}${r['mode'] == 'PERSEN' ? '%' : ' Rp'}'),
        subtitle: Text((r['catatan'] as String?) ?? 'Perubahan admin'), trailing: const Icon(Icons.lock_outline, color: muted)))).toList())),
    const FieldLabel('Database Google Sheets'),
    Card(child: Column(children: [
      ListTile(leading: const Icon(Icons.account_circle_outlined, color: teal), title: const Text('Akun Google'), subtitle: Text(widget.email)),
      if (widget.spreadsheetUrl != null) ListTile(leading: const Icon(Icons.link, color: teal),
        title: const Text('Link Google Sheets'), subtitle: Text(widget.spreadsheetUrl!, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: IconButton(tooltip: 'Salin link', icon: const Icon(Icons.copy), onPressed: () async {
          await Clipboard.setData(ClipboardData(text: widget.spreadsheetUrl!));
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link spreadsheet disalin.')));
        })),
       ListTile(leading: const Icon(Icons.sync, color: teal), title: const Text('Sinkronisasi penuh'),
         subtitle: Text(widget.spreadsheetId == null
           ? 'Ketuk untuk menghubungkan Google Sheets'
           : 'Kirim antrean lokal dan ambil pembaruan dari perangkat lain'),
        trailing: IconButton(onPressed: syncing ? null : syncNow,
          icon: syncing ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.sync))),
      FutureBuilder<int>(future: widget.store.pendingCount(), builder: (context, snap) => ListTile(
        leading: const Icon(Icons.cloud_off_outlined, color: teal), title: const Text('Antrean lokal'),
        subtitle: Text('${snap.data ?? 0} transaksi/perubahan menunggu sinkronisasi'))),
    ])),
    const SizedBox(height: 16),
    SizedBox(width: double.infinity, child: OutlinedButton.icon(
      style: OutlinedButton.styleFrom(foregroundColor: red),
      onPressed: syncing ? null : clearAll,
      icon: const Icon(Icons.delete_forever_outlined),
      label: const Text('Bersihkan Semua Data'),
    )),
    const SizedBox(height: 12),
    SizedBox(width: double.infinity, child: OutlinedButton.icon(
      onPressed: widget.onLogout, icon: const Icon(Icons.logout), label: const Text('Keluar (Logout)'))),
  ]));
  Future<void> save() async {
    final n = double.tryParse(value.text.replaceAll(',', '.'));
    if (n == null) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Masukkan nilai potongan yang valid.'))); return; }
    setState(() => busy = true);
    try { await widget.store.setFee(mode, n, note.text); await load(); widget.changed(); note.clear();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Potongan admin tersimpan.')));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
    if (mounted) setState(() => busy = false);
  }
  Future<void> syncNow() async {
    setState(() => syncing = true);
    try {
      await widget.onSync();
      await load();
      widget.changed();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Data berhasil disinkronkan.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
    if (mounted) setState(() => syncing = false);
  }
  Future<void> clearAll() async {
    final confirmed = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Bersihkan semua data?'),
      content: const Text('Data nasabah, transaksi, dan riwayat potongan admin di perangkat ini dan spreadsheet akan dihapus permanen. Pengaturan potongan kembali ke 2%. Perangkat lain akan menghapus data lokalnya saat sinkronisasi berikutnya.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Batal')),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: red),
          onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Hapus Semua')),
      ],
    ));
    if (confirmed != true || !mounted) return;
    setState(() => syncing = true);
    try {
      await widget.onClearAll();
      await load();
      widget.changed();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Data aplikasi dan spreadsheet sudah dibersihkan.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Data belum berhasil dibersihkan: $e')));
      }
    }
    if (mounted) setState(() => syncing = false);
  }
}

class EntryCard extends StatelessWidget {
  const EntryCard({super.key, required this.row, required this.onTap, this.permanent = false});
  final Map<String, Object?> row; final VoidCallback onTap; final bool permanent;
  @override Widget build(BuildContext context) {
    final deposit = row['tipe'] == 'SETOR'; final canceled = row['status'] == 'BATAL';
    final date = DateTime.tryParse(row['tanggal_waktu'] as String) ?? DateTime.now();
    final kg = (row['jumlah_kg'] as num?)?.toDouble() ?? 0;
    final net = (row['total_bersih'] as num).round();
    return Card(child: ListTile(onTap: onTap,
      leading: CircleAvatar(backgroundColor: mint, child: Icon(deposit ? Icons.south_west : Icons.north_east, color: deposit ? green : teal)),
      title: Row(children: [Expanded(child: Text(row['nasabah_nama'] as String, style: const TextStyle(fontWeight: FontWeight.w700))),
        if (canceled) const Pill('BATAL', red)]),
      subtitle: Text('${deposit ? 'Setor • ${kg.toString().replaceAll('.', ',')} kg' : 'Tarik • Permanen'} • ${date.day.toString().padLeft(2,'0')}/${date.month.toString().padLeft(2,'0')} • ${row['sync_status'] == 'SYNCED' ? 'Tersinkron' : 'Menunggu sync'}${((row['catatan'] as String?)?.isNotEmpty ?? false) ? ' • ${row['catatan'] as String}' : ''}',
        maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Text((deposit ? '+ ' : '- ') + rupiah(net), style: TextStyle(color: deposit ? green : teal, fontWeight: FontWeight.w800, fontSize: 12))));
  }
}

Future<void> details(BuildContext context, Store store, Map<String, Object?> row, VoidCallback changed) async {
  final deposit = row['tipe'] == 'SETOR';
  await showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true, builder: (sheet) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Detail ${deposit ? 'Setoran' : 'Penarikan'}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: ink)),
      line('Nasabah', row['nasabah_nama'].toString()), line('Nominal kotor', rupiah(row['nominal_kotor'] as num)),
      if (deposit) line('Potongan admin', '- ${rupiah(row['potongan_admin'] as num)}'),
      line(deposit ? 'Masuk saldo bersih' : 'Nominal tarik', rupiah(row['total_bersih'] as num), color: teal, bold: true),
      line('Saldo sebelum transaksi', rupiah(row['saldo_sebelum'] as num)), line('Saldo sesudah transaksi', rupiah(row['saldo_sesudah'] as num)),
      line('Status sync', (row['sync_status'] ?? 'PENDING').toString()),
      line('Perangkat penginput', (row['source_device'] ?? 'Android').toString()),
      if (deposit && row['status'] == 'AKTIF') Padding(padding: const EdgeInsets.only(top: 12), child: SizedBox(width: double.infinity,
        child: OutlinedButton.icon(style: OutlinedButton.styleFrom(foregroundColor: red), icon: const Icon(Icons.cancel_outlined), label: const Text('Batalkan Transaksi'),
          onPressed: () async { final ok = await showDialog<bool>(context: sheet, builder: (c) => AlertDialog(title: const Text('Batalkan setoran?'),
            content: const Text('Transaksi diberi status BATAL dan tetap tercatat.'), actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Kembali')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Batalkan'))]));
            if (ok == true) { await store.cancelDeposit(row['id'] as String); if (sheet.mounted) Navigator.pop(sheet); changed(); }
          }))),
      if (!deposit) const Padding(padding: EdgeInsets.only(top: 12), child: PermanentNote()),
    ])));
}

Widget chips(List<String> values, String selected, ValueChanged<String> onSelect, [Map<String, String>? labels]) =>
  Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Wrap(spacing: 7, children: values.map((v) =>
    ChoiceChip(label: Text(labels?[v] ?? v), selected: selected == v, onSelected: (_) => onSelect(v))).toList()));

Widget line(String label, String value, {Color color = ink, bool bold = false}) =>
  Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(children: [
    Expanded(child: Text(label, style: TextStyle(color: bold ? color : muted, fontWeight: bold ? FontWeight.w700 : FontWeight.w400))),
    const SizedBox(width: 8), Flexible(child: Text(value, textAlign: TextAlign.end, style: TextStyle(color: color, fontWeight: bold ? FontWeight.w800 : FontWeight.w600))),
  ]));

class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key}); final String text;
  @override Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, color: ink)));
}
class PermanentNote extends StatelessWidget {
  const PermanentNote({super.key});
  @override Widget build(BuildContext context) => Card(color: const Color(0xFFFFF8E1), child: const ListTile(
    leading: Icon(Icons.lock_outline, color: Color(0xFF92400E)),
    title: Text('Catatan penarikan bersifat permanen', style: TextStyle(fontWeight: FontWeight.w700)),
    subtitle: Text('Log penarikan tidak dapat dihapus atau dibatalkan.')));
}
class Pill extends StatelessWidget {
  const Pill(this.text, this.color, {super.key}); final String text; final Color color;
  @override Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(color: color.withValues(alpha: .1), borderRadius: BorderRadius.circular(40)),
    child: Text(text, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w800)));
}
class Empty extends StatelessWidget {
  const Empty({super.key, required this.icon, required this.title, required this.detail});
  final IconData icon; final String title, detail;
  @override Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(vertical: 32), child: Column(children: [
    Icon(icon, size: 38, color: teal), const SizedBox(height: 10),
    Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: ink)),
    const SizedBox(height: 5), Text(detail, textAlign: TextAlign.center, style: const TextStyle(color: muted)),
  ]));
}
