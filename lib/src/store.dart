part of '../main.dart';

class Fee {
  const Fee(this.mode, this.value);
  final String mode;
  final double value;
  int cut(int gross) =>
      mode == 'PERSEN' ? (gross * value / 100).round() : value.round();
  String get label => mode == 'PERSEN'
      ? '${value.toStringAsFixed(value % 1 == 0 ? 0 : 1)}%'
      : rupiah(value);
}

class Store {
  Store(this.db);
  final Database db;

  Future<String?> getAppValue(String key) async {
    final rows =
        await db.query('app_state', where: 'key=?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setAppValue(String key, String value) =>
      db.insert('app_state', {'key': key, 'value': value},
          conflictAlgorithm: ConflictAlgorithm.replace);

  static Future<Store> open() async {
    final file = kIsWeb
        ? 'banksampah.db'
        : path.join(await getDatabasesPath(), 'banksampah.db');
    final db = await openDatabase(file, version: 3, onCreate: (db, _) async {
      await db.execute(
          "CREATE TABLE nasabah(id TEXT PRIMARY KEY,nama TEXT NOT NULL COLLATE NOCASE UNIQUE,created_at TEXT NOT NULL,sync_status TEXT NOT NULL DEFAULT 'PENDING')");
      await db.execute('''CREATE TABLE transaksi(
        id TEXT PRIMARY KEY,tipe TEXT NOT NULL,nasabah_id TEXT NOT NULL,nasabah_nama TEXT NOT NULL,
        jumlah_kg REAL NOT NULL DEFAULT 0,nominal_kotor INTEGER NOT NULL,persen_admin REAL NOT NULL DEFAULT 0,
        potongan_admin INTEGER NOT NULL DEFAULT 0,total_bersih INTEGER NOT NULL,status TEXT NOT NULL DEFAULT 'AKTIF',
        catatan TEXT,tanggal_waktu TEXT NOT NULL,source_device TEXT NOT NULL DEFAULT 'Android',
        sync_status TEXT NOT NULL DEFAULT 'PENDING',synced_at TEXT,saldo_sebelum INTEGER NOT NULL DEFAULT 0,
        saldo_sesudah INTEGER NOT NULL DEFAULT 0,rincian_sampah TEXT NOT NULL DEFAULT '')''');
      await db.execute(
          'CREATE TABLE pengaturan(id INTEGER PRIMARY KEY CHECK(id=1),mode TEXT NOT NULL,nilai REAL NOT NULL)');
      await db.execute(
          '''CREATE TABLE riwayat_admin(id TEXT PRIMARY KEY,mode TEXT NOT NULL,mode_lama TEXT NOT NULL,nilai_lama REAL NOT NULL,
        nilai_baru REAL NOT NULL,catatan TEXT,diubah_pada TEXT NOT NULL,sync_status TEXT NOT NULL DEFAULT 'PENDING')''');
      await db.execute(
          'CREATE TABLE sync_cursor(sheet TEXT PRIMARY KEY,row_index INTEGER NOT NULL)');
      await db.execute(
          'CREATE TABLE app_state(key TEXT PRIMARY KEY,value TEXT NOT NULL)');
      await db.insert('pengaturan', {'id': 1, 'mode': 'PERSEN', 'nilai': 2});
      await db.insert('riwayat_admin', {
        'id': newId(),
        'mode': 'PERSEN',
        'mode_lama': 'PERSEN',
        'nilai_lama': 0,
        'nilai_baru': 2,
        'catatan': 'Inisialisasi default 2%',
        'diubah_pada': DateTime.now().toIso8601String()
      });
    }, onUpgrade: (db, oldVersion, newVersion) async {
      if (oldVersion < 2) {
        await db.execute(
            'CREATE TABLE app_state(key TEXT PRIMARY KEY,value TEXT NOT NULL)');
      }
      if (oldVersion < 3) {
        await db.execute(
            "ALTER TABLE transaksi ADD COLUMN rincian_sampah TEXT NOT NULL DEFAULT ''");
        await db.execute(
            "ALTER TABLE nasabah ADD COLUMN sync_status TEXT NOT NULL DEFAULT 'SYNCED'");
      }
    });
    return Store(db);
  }

  Future<Fee> fee() async {
    final rows = await db.query('pengaturan', where: 'id=1', limit: 1);
    return Fee(
        rows.first['mode'] as String, (rows.first['nilai'] as num).toDouble());
  }

  Future<List<Map<String, Object?>>> customers() => db.rawQuery('''
    SELECT n.id,n.nama,
    COALESCE(SUM(CASE WHEN t.status='AKTIF' AND t.tipe='SETOR' THEN t.total_bersih
      WHEN t.status='AKTIF' AND t.tipe='TARIK' THEN -t.total_bersih ELSE 0 END),0) saldo,
    COALESCE(SUM(CASE WHEN t.status='AKTIF' AND t.tipe='SETOR' THEN t.total_bersih ELSE 0 END),0) setor,
    COALESCE(SUM(CASE WHEN t.status='AKTIF' AND t.tipe='TARIK' THEN t.total_bersih ELSE 0 END),0) tarik
    FROM nasabah n LEFT JOIN transaksi t ON n.id=t.nasabah_id GROUP BY n.id ORDER BY n.nama
  ''');

  Future<List<Map<String, Object?>>> entries(
      {String? type, String? status}) async {
    final clauses = <String>[];
    final args = <Object?>[];
    if (type != null && type != 'SEMUA') {
      clauses.add('tipe=?');
      args.add(type);
    }
    if (status != null && status != 'SEMUA') {
      clauses.add('status=?');
      args.add(status);
    }
    return db.query('transaksi',
        where: clauses.isEmpty ? null : clauses.join(' AND '),
        whereArgs: args,
        orderBy: 'tanggal_waktu DESC');
  }

  Future<Map<String, num>> totals() async {
    final now = DateTime.now();
    final day = now.toIso8601String().substring(0, 10);
    final r = (await db.rawQuery('''SELECT
      COALESCE(SUM(CASE WHEN status='AKTIF' AND tipe='SETOR' THEN total_bersih
        WHEN status='AKTIF' AND tipe='TARIK' THEN -total_bersih ELSE 0 END),0) saldo,
      COALESCE(SUM(CASE WHEN status='AKTIF' AND tipe='SETOR' THEN jumlah_kg ELSE 0 END),0) total_kg,
      COALESCE(SUM(CASE WHEN status='AKTIF' AND tipe='SETOR' AND substr(tanggal_waktu,1,10)=? THEN total_bersih ELSE 0 END),0) masuk,
      COALESCE(SUM(CASE WHEN status='AKTIF' AND tipe='SETOR' AND substr(tanggal_waktu,1,10)=? THEN potongan_admin ELSE 0 END),0) admin,
      COALESCE(SUM(CASE WHEN status='AKTIF' AND tipe='TARIK' AND substr(tanggal_waktu,1,10)=? THEN total_bersih ELSE 0 END),0) tarik
      FROM transaksi''', [day, day, day])).first;
    return {
      'saldo': r['saldo'] as num,
      'total_kg': r['total_kg'] as num,
      'masuk': r['masuk'] as num,
      'admin': r['admin'] as num,
      'tarik': r['tarik'] as num
    };
  }

  Future<void> record(
      {required String name,
      required String type,
      required int amount,
      double kg = 0,
      List<WasteItem> items = const [],
      String note = ''}) async {
    final clean = name.trim();
    final gross = type == 'SETOR' ? WasteItem.total(items) : amount;
    if (clean.isEmpty || gross < 1) {
      throw Exception('Isi nama dan nominal transaksi.');
    }
    await db.transaction((tx) async {
      var found = await tx.query('nasabah',
          where: 'nama=?', whereArgs: [clean], limit: 1);
      if (found.isEmpty) {
        await tx.insert('nasabah', {
          'id': newId(),
          'nama': clean,
          'created_at': DateTime.now().toIso8601String(),
          'sync_status': 'PENDING',
        });
        found = await tx.query('nasabah',
            where: 'nama=?', whereArgs: [clean], limit: 1);
      }
      final person = found.first;
      final b = (await tx.rawQuery('''SELECT COALESCE(SUM(CASE
        WHEN status='AKTIF' AND tipe='SETOR' THEN total_bersih
        WHEN status='AKTIF' AND tipe='TARIK' THEN -total_bersih ELSE 0 END),0) saldo
        FROM transaksi WHERE nasabah_id=?''', [person['id']])).first['saldo']
          as num;
      final before = b.round();
      final frow =
          (await tx.query('pengaturan', where: 'id=1', limit: 1)).first;
      final setting =
          Fee(frow['mode'] as String, (frow['nilai'] as num).toDouble());
      if (type == 'TARIK' && gross > before) {
        throw Exception('Saldo tersedia hanya ${rupiah(before)}.');
      }
      final deduction = type == 'SETOR' ? min(gross, setting.cut(gross)) : 0;
      final net = type == 'SETOR' ? max(0, gross - deduction) : gross;
      await tx.insert('transaksi', {
        'id': newId(),
        'tipe': type,
        'nasabah_id': person['id'],
        'nasabah_nama': person['nama'],
        'jumlah_kg': type == 'SETOR'
            ? items.fold<double>(0, (sum, item) => sum + item.kg)
            : 0,
        'rincian_sampah': type == 'SETOR'
            ? jsonEncode(items.map((i) => i.toJson()).toList())
            : '',
        'nominal_kotor': gross,
        'persen_admin':
            type == 'SETOR' && setting.mode == 'PERSEN' ? setting.value : 0,
        'potongan_admin': deduction,
        'total_bersih': net,
        'status': 'AKTIF',
        'catatan': note.trim(),
        'tanggal_waktu': DateTime.now().toIso8601String(),
        'source_device': kIsWeb ? 'Web' : 'Android',
        'sync_status': 'PENDING',
        'saldo_sebelum': before,
        'saldo_sesudah': type == 'SETOR' ? before + net : before - net
      });
    });
  }

  Future<void> cancelDeposit(String id) =>
      db.update('transaksi', {'status': 'BATAL', 'sync_status': 'PENDING'},
          where: "id=? AND tipe='SETOR' AND status='AKTIF'", whereArgs: [id]);

  Future<void> editDeposit(
      String id, String name, List<WasteItem> items, String note) async {
    final clean = name.trim();
    if (clean.isEmpty ||
        items.isEmpty ||
        items.any((i) =>
            !i.kg.isFinite || !i.price.isFinite || i.kg <= 0 || i.price <= 0)) {
      throw Exception('Isi nama, kategori, berat, dan harga dengan benar.');
    }
    final amount = WasteItem.total(items);
    if (amount < 1) throw Exception('Total setoran harus lebih dari nol.');
    await db.transaction((tx) async {
      final rows = await tx.query('transaksi',
          where: "id=? AND tipe='SETOR' AND status='AKTIF'", whereArgs: [id]);
      if (rows.isEmpty) throw Exception('Setoran aktif tidak ditemukan.');
      final old = rows.first;
      var people = await tx.query('nasabah',
          where: 'nama=?', whereArgs: [clean], limit: 1);
      if (people.isEmpty) {
        await tx.insert('nasabah', {
          'id': newId(),
          'nama': clean,
          'created_at': DateTime.now().toIso8601String(),
          'sync_status': 'PENDING',
        });
        people = await tx.query('nasabah',
            where: 'nama=?', whereArgs: [clean], limit: 1);
      }
      final person = people.first;
      final percent = (old['persen_admin'] as num).toDouble();
      final calculatedCut = percent > 0
          ? (amount * percent / 100).round()
          : (old['potongan_admin'] as num).toInt();
      final cut = min(amount, calculatedCut);
      final net = max(0, amount - cut);
      Future<int> balance(String customer, {String? before}) async {
        final result = await tx.rawQuery('''SELECT COALESCE(SUM(CASE
          WHEN tipe='SETOR' THEN total_bersih WHEN tipe='TARIK' THEN -total_bersih ELSE 0 END),0) saldo
          FROM transaksi WHERE nasabah_id=? AND id<>? AND status='AKTIF'
          ${before == null ? '' : 'AND tanggal_waktu<?'}''',
            [customer, id, if (before != null) before]);
        return (result.first['saldo'] as num).round();
      }

      final target = person['id'] as String;
      final previous = old['nasabah_id'] as String;
      if ((target == previous && await balance(target) + net < 0) ||
          (target != previous && await balance(previous) < 0)) {
        throw Exception('Perubahan membuat saldo nasabah negatif.');
      }
      final before =
          await balance(target, before: old['tanggal_waktu'] as String);
      await tx.update(
          'transaksi',
          {
            'nasabah_id': target,
            'nasabah_nama': person['nama'],
            'jumlah_kg': items.fold<double>(0, (sum, i) => sum + i.kg),
            'rincian_sampah': jsonEncode(items.map((i) => i.toJson()).toList()),
            'nominal_kotor': amount,
            'potongan_admin': cut,
            'total_bersih': net,
            'catatan': note.trim(),
            'saldo_sebelum': before,
            'saldo_sesudah': before + net,
            'sync_status': 'PENDING',
          },
          where: 'id=?',
          whereArgs: [id]);
    });
  }

  Future<void> renameCustomer(String id, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) throw Exception('Nama nasabah wajib diisi.');
    await db.transaction((tx) async {
      final duplicate = await tx
          .query('nasabah', where: 'nama=? AND id<>?', whereArgs: [clean, id]);
      if (duplicate.isNotEmpty) {
        throw Exception('Nama nasabah sudah digunakan.');
      }
      await tx.update('nasabah', {'nama': clean, 'sync_status': 'PENDING'},
          where: 'id=?', whereArgs: [id]);
      await tx.update(
          'transaksi', {'nasabah_nama': clean, 'sync_status': 'PENDING'},
          where: 'nasabah_id=?', whereArgs: [id]);
    });
  }

  Future<void> setFee(String mode, double value, String note) async {
    if (value < 0 || (mode == 'PERSEN' && value > 100)) {
      throw Exception(
          'Persentase harus 0–100 atau nominal tidak boleh negatif.');
    }
    await db.transaction((tx) async {
      final old = (await tx.query('pengaturan', where: 'id=1', limit: 1)).first;
      await tx.update('pengaturan', {'mode': mode, 'nilai': value},
          where: 'id=1');
      await tx.insert('riwayat_admin', {
        'id': newId(),
        'mode': mode,
        'mode_lama': old['mode'],
        'nilai_lama': old['nilai'],
        'nilai_baru': value,
        'catatan': note,
        'diubah_pada': DateTime.now().toIso8601String()
      });
    });
  }

  String _cell(List<Object?> row, int index, [String fallback = '']) =>
      index < row.length ? (row[index]?.toString() ?? fallback) : fallback;

  double _decimal(List<Object?> row, int index) =>
      double.tryParse(_cell(row, index, '0')) ?? 0;
  int _integer(List<Object?> row, int index) =>
      double.tryParse(_cell(row, index, '0'))?.round() ?? 0;

  Future<int> _cursor(String sheet) async {
    final rows = await db.query('sync_cursor',
        where: 'sheet=?', whereArgs: [sheet], limit: 1);
    return rows.isEmpty ? 1 : (rows.first['row_index'] as num).toInt();
  }

  Future<void> _setCursor(String sheet, int row) =>
      db.insert('sync_cursor', {'sheet': sheet, 'row_index': row},
          conflictAlgorithm: ConflictAlgorithm.replace);

  Future<int> pendingCount() async {
    final row = (await db.rawQuery('''SELECT
      (SELECT COUNT(*) FROM nasabah WHERE sync_status='PENDING') +
      (SELECT COUNT(*) FROM transaksi WHERE sync_status='PENDING') +
      (SELECT COUNT(*) FROM riwayat_admin WHERE sync_status='PENDING') AS count'''))
        .first;
    return (row['count'] as num).toInt();
  }

  Future<void> sync(GoogleSheetsSync api, String spreadsheetId) async {
    final now = DateTime.now().toIso8601String();

    // Numeric sheet IDs are row-based; hidden UUIDs remain the stable sync keys.
    final remoteCustomerRows = await api.values(spreadsheetId, 'Nasabah!A:H');
    final customerNumberByUuid = <String, String>{};
    final customerRowByUuid = <String, int>{};
    final customerRepairs = <Map<String, Object?>>[];
    for (var i = 1; i < remoteCustomerRows.length; i++) {
      final uuid = _cell(remoteCustomerRows[i], 7);
      if (uuid.isEmpty) continue;
      final rowNumber = i + 1;
      final parsedId = int.tryParse(_cell(remoteCustomerRows[i], 0));
      final numberId = parsedId == null || parsedId < 1 ? i : parsedId;
      final formattedNumberId = GoogleSheetsSync.formatId(numberId);
      if (parsedId == null ||
          parsedId < 1 ||
          _cell(remoteCustomerRows[i], 0) != formattedNumberId) {
        customerRepairs.add({
          'range': 'Nasabah!A$rowNumber',
          'values': [
            [formattedNumberId]
          ]
        });
      }
      if (_cell(remoteCustomerRows[i], 4).isEmpty) {
        customerRepairs.add({
          'range': 'Nasabah!E$rowNumber:G$rowNumber',
          'values': [
            [
              '=SUMIFS(Transaksi!I:I,Transaksi!C:C,A$rowNumber,Transaksi!B:B,"SETOR",Transaksi!J:J,"AKTIF")',
              '=SUMIFS(Transaksi!I:I,Transaksi!C:C,A$rowNumber,Transaksi!B:B,"TARIK",Transaksi!J:J,"AKTIF")',
              '=E$rowNumber-F$rowNumber',
            ]
          ]
        });
      }
      customerNumberByUuid[uuid] = formattedNumberId;
      customerRowByUuid[uuid] = rowNumber;
    }
    await api.batchUpdateValues(spreadsheetId, customerRepairs,
        valueInputOption: 'USER_ENTERED');
    final localCustomers = await db.query('nasabah', orderBy: 'created_at');
    final customerAdds = <List<Object?>>[];
    final customerSyncIds = <String>[];
    for (final c in localCustomers) {
      final id = c['id'] as String;
      final existingRow = customerRowByUuid[id];
      if (existingRow != null) {
        if (c['sync_status'] == 'PENDING') {
          await api.update(spreadsheetId, 'Nasabah!B$existingRow', [
            [c['nama']]
          ]);
          await api.update(spreadsheetId, 'Nasabah!D$existingRow', [
            [GoogleSheetsSync.dateSerial(now)]
          ]);
          customerSyncIds.add(id);
        }
        continue;
      }
      customerSyncIds.add(id);
      customerAdds.add([
        null,
        c['nama'],
        GoogleSheetsSync.dateSerial(c['created_at']),
        GoogleSheetsSync.dateSerial(c['created_at']),
        null,
        null,
        null,
        id
      ]);
    }
    final customerFirstRow =
        await api.append(spreadsheetId, 'Nasabah!A:H', customerAdds);
    if (customerFirstRow != null) {
      final customerRows = <List<Object?>>[];
      for (var i = 0; i < customerAdds.length; i++) {
        final rowNumber = customerFirstRow + i;
        final numberId = GoogleSheetsSync.formatId(rowNumber - 1);
        final row = customerAdds[i];
        final uuid = row[7] as String;
        customerNumberByUuid[uuid] = numberId;
        customerRows.add([
          numberId,
          row[1],
          row[2],
          row[3],
          '=SUMIFS(Transaksi!I:I,Transaksi!C:C,A$rowNumber,Transaksi!B:B,"SETOR",Transaksi!J:J,"AKTIF")',
          '=SUMIFS(Transaksi!I:I,Transaksi!C:C,A$rowNumber,Transaksi!B:B,"TARIK",Transaksi!J:J,"AKTIF")',
          '=E$rowNumber-F$rowNumber',
          uuid,
        ]);
      }
      await api.update(
          spreadsheetId,
          'Nasabah!A$customerFirstRow:H${customerFirstRow + customerRows.length - 1}',
          customerRows,
          valueInputOption: 'USER_ENTERED');
    }
    if (customerSyncIds.isNotEmpty) {
      final batch = db.batch();
      for (final id in customerSyncIds) {
        batch.update('nasabah', {'sync_status': 'SYNCED'},
            where: 'id=?', whereArgs: [id]);
      }
      await batch.commit(noResult: true);
    }

    final remoteTransactionRows =
        await api.values(spreadsheetId, 'Transaksi!A:T');
    final transactionRows = <String, int>{};
    final transactionRepairs = <Map<String, Object?>>[];
    for (var i = 1; i < remoteTransactionRows.length; i++) {
      final id = _cell(remoteTransactionRows[i], 14);
      if (id.isEmpty) continue;
      transactionRows[id] = i + 1;
      final numberId = int.tryParse(_cell(remoteTransactionRows[i], 0));
      if (numberId == null || numberId < 1) {
        transactionRepairs.add({
          'range': 'Transaksi!A${i + 1}',
          'values': [
            [GoogleSheetsSync.formatId(i)]
          ]
        });
      } else if (_cell(remoteTransactionRows[i], 0) !=
          GoogleSheetsSync.formatId(numberId)) {
        transactionRepairs.add({
          'range': 'Transaksi!A${i + 1}',
          'values': [
            [GoogleSheetsSync.formatId(numberId)]
          ]
        });
      }
    }
    await api.batchUpdateValues(spreadsheetId, transactionRepairs);
    final localPending = await db.query('transaksi',
        where: "sync_status='PENDING'", orderBy: 'tanggal_waktu');
    final transactionAdds = <List<Object?>>[];
    final transactionSyncIds = <String>[];
    for (final t in localPending) {
      final id = t['id'] as String;
      final remoteRow = transactionRows[id];
      final customerNumberId = customerNumberByUuid[t['nasabah_id'] as String];
      if (customerNumberId == null) {
        throw Exception('ID nasabah belum tersinkron. Coba sinkronkan ulang.');
      }
      final values = <Object?>[
        t['tipe'],
        customerNumberId,
        t['nasabah_nama'],
        t['jumlah_kg'],
        t['nominal_kotor'],
        t['persen_admin'],
        t['potongan_admin'],
        t['total_bersih'],
        t['status'],
        t['catatan'],
        GoogleSheetsSync.dateSerial(t['tanggal_waktu']),
        t['source_device'],
        GoogleSheetsSync.dateSerial(now),
        id,
        t['nasabah_id'],
        GoogleSheetsSync.wasteDetails(t['rincian_sampah']),
        t['rincian_sampah'] ?? '',
        t['saldo_sebelum'],
        t['saldo_sesudah'],
      ];
      if (remoteRow != null) {
        await api.update(
            spreadsheetId, 'Transaksi!B$remoteRow:T$remoteRow', [values]);
      } else {
        transactionAdds.add([null, ...values]);
        transactionSyncIds.add(id);
        continue;
      }
      transactionSyncIds.add(id);
    }
    final transactionFirstRow =
        await api.append(spreadsheetId, 'Transaksi!A:T', transactionAdds);
    if (transactionFirstRow != null) {
      await api.update(
          spreadsheetId,
          'Transaksi!A$transactionFirstRow:A${transactionFirstRow + transactionAdds.length - 1}',
          List.generate(transactionAdds.length,
              (i) => [GoogleSheetsSync.formatId(transactionFirstRow + i - 1)]));
    }
    if (transactionSyncIds.isNotEmpty) {
      final batch = db.batch();
      for (final id in transactionSyncIds) {
        batch.update('transaksi', {'sync_status': 'SYNCED', 'synced_at': now},
            where: 'id=?', whereArgs: [id]);
      }
      await batch.commit(noResult: true);
    }

    final remoteFeeRows =
        await api.values(spreadsheetId, "'${GoogleSheetsSync.feeSheet}'!A:J");
    final remoteFeeIds = remoteFeeRows.map((r) => _cell(r, 9)).toSet();
    final feeRepairs = <Map<String, Object?>>[];
    for (var i = 1; i < remoteFeeRows.length; i++) {
      if (_cell(remoteFeeRows[i], 9).isEmpty) continue;
      final numberId = int.tryParse(_cell(remoteFeeRows[i], 0));
      if (numberId == null || numberId < 1) {
        feeRepairs.add({
          'range': "'${GoogleSheetsSync.feeSheet}'!A${i + 1}",
          'values': [
            [GoogleSheetsSync.formatId(i)]
          ]
        });
      } else if (_cell(remoteFeeRows[i], 0) !=
          GoogleSheetsSync.formatId(numberId)) {
        feeRepairs.add({
          'range': "'${GoogleSheetsSync.feeSheet}'!A${i + 1}",
          'values': [
            [GoogleSheetsSync.formatId(numberId)]
          ]
        });
      }
    }
    await api.batchUpdateValues(spreadsheetId, feeRepairs);
    final hasInitialFee = remoteFeeRows
        .any((r) => _cell(r, 5).startsWith('Inisialisasi default'));
    final localFees = await db.query('riwayat_admin',
        where: "sync_status='PENDING'", orderBy: 'diubah_pada');
    final feeAdds = <List<Object?>>[];
    final feeSyncIds = <String>[];
    for (final f in localFees) {
      final id = f['id'] as String;
      final isDuplicateInitial =
          _cell([f['catatan']], 0).startsWith('Inisialisasi default') &&
              hasInitialFee;
      if (!remoteFeeIds.contains(id) && !isDuplicateInitial) {
        feeAdds.add([
          null,
          f['mode_lama'],
          f['nilai_lama'],
          f['mode'],
          f['nilai_baru'],
          f['catatan'],
          GoogleSheetsSync.dateSerial(f['diubah_pada']),
          kIsWeb ? 'Web' : 'Android',
          GoogleSheetsSync.dateSerial(now),
          id,
        ]);
      }
      feeSyncIds.add(id);
    }
    final feeFirstRow = await api.append(
        spreadsheetId, "'${GoogleSheetsSync.feeSheet}'!A:J", feeAdds);
    if (feeFirstRow != null) {
      await api.update(
          spreadsheetId,
          "'${GoogleSheetsSync.feeSheet}'!A$feeFirstRow:A${feeFirstRow + feeAdds.length - 1}",
          List.generate(feeAdds.length,
              (i) => [GoogleSheetsSync.formatId(feeFirstRow + i - 1)]));
    }
    if (feeSyncIds.isNotEmpty) {
      final batch = db.batch();
      for (final id in feeSyncIds) {
        batch.update('riwayat_admin', {'sync_status': 'SYNCED'},
            where: 'id=?', whereArgs: [id]);
      }
      await batch.commit(noResult: true);
    }

    // Pull only rows added since this device's last successful import.
    final customerCursor = await _cursor('Nasabah');
    final customerDelta =
        await api.values(spreadsheetId, 'Nasabah!A${customerCursor + 1}:H');
    for (final row in customerDelta) {
      if (_cell(row, 7).isEmpty || _cell(row, 1).isEmpty) continue;
      await db.insert(
          'nasabah',
          {
            'id': _cell(row, 7),
            'nama': _cell(row, 1),
            'created_at':
                row.length > 2 ? GoogleSheetsSync.dateText(row[2]) ?? now : now,
            'sync_status': 'SYNCED',
          },
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    if (customerDelta.isNotEmpty) {
      await _setCursor('Nasabah', customerCursor + customerDelta.length);
    }
    final latestCustomers = await api.values(spreadsheetId, 'Nasabah!A:H');
    for (final row in latestCustomers.skip(1)) {
      final id = _cell(row, 7);
      final name = _cell(row, 1);
      if (id.isEmpty || name.isEmpty) continue;
      await db.update('nasabah', {'nama': name},
          where: "id=? AND sync_status='SYNCED'",
          whereArgs: [id],
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }

    final transactionCursor = await _cursor('Transaksi');
    final transactionDelta = await api.values(
        spreadsheetId, 'Transaksi!A${transactionCursor + 1}:T');
    for (final row in transactionDelta) {
      if (_cell(row, 14).isEmpty || _cell(row, 1).isEmpty) continue;
      await db.insert(
          'transaksi',
          {
            'id': _cell(row, 14),
            'tipe': _cell(row, 1),
            'nasabah_id': _cell(row, 15),
            'nasabah_nama': _cell(row, 3),
            'jumlah_kg': _decimal(row, 4),
            'nominal_kotor': _integer(row, 5),
            'persen_admin': _decimal(row, 6),
            'potongan_admin': _integer(row, 7),
            'total_bersih': _integer(row, 8),
            'status': _cell(row, 9, 'AKTIF'),
            'catatan': _cell(row, 10),
            'tanggal_waktu': row.length > 11
                ? GoogleSheetsSync.dateText(row[11]) ?? now
                : now,
            'source_device': _cell(row, 12, 'Android'),
            'sync_status': 'SYNCED',
            'synced_at': row.length > 13
                ? GoogleSheetsSync.dateText(row[13]) ?? now
                : now,
            'rincian_sampah': _cell(row, 17),
            'saldo_sebelum': _integer(row, 18),
            'saldo_sesudah': _integer(row, 19),
          },
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    if (transactionDelta.isNotEmpty) {
      await _setCursor(
          'Transaksi', transactionCursor + transactionDelta.length);
    }

    // Read the latest rows after uploads so edits from other devices are visible.
    final latestTransactions = await api.values(spreadsheetId, 'Transaksi!A:T');
    for (final row in latestTransactions.skip(1)) {
      final id = _cell(row, 14);
      if (id.isEmpty || _cell(row, 1).isEmpty) continue;
      await db.update(
          'transaksi',
          {
            'tipe': _cell(row, 1),
            'nasabah_id': _cell(row, 15),
            'nasabah_nama': _cell(row, 3),
            'jumlah_kg': _decimal(row, 4),
            'nominal_kotor': _integer(row, 5),
            'persen_admin': _decimal(row, 6),
            'potongan_admin': _integer(row, 7),
            'total_bersih': _integer(row, 8),
            'status': _cell(row, 9, 'AKTIF'),
            'catatan': _cell(row, 10),
            'tanggal_waktu': row.length > 11
                ? GoogleSheetsSync.dateText(row[11]) ?? _cell(row, 11)
                : '',
            'source_device': _cell(row, 12, 'Android'),
            'rincian_sampah': _cell(row, 17),
            if (_cell(row, 18).isNotEmpty) 'saldo_sebelum': _integer(row, 18),
            if (_cell(row, 19).isNotEmpty) 'saldo_sesudah': _integer(row, 19),
          },
          where: "id=? AND sync_status='SYNCED'",
          whereArgs: [id]);
    }

    final feeCursor = await _cursor('RiwayatAdminFee');
    final feeDelta = await api.values(
        spreadsheetId, "'${GoogleSheetsSync.feeSheet}'!A${feeCursor + 1}:J");
    for (final row in feeDelta) {
      if (_cell(row, 9).isEmpty) continue;
      await db.insert(
          'riwayat_admin',
          {
            'id': _cell(row, 9),
            'mode_lama': _cell(row, 1, 'PERSEN'),
            'nilai_lama': _decimal(row, 2),
            'mode': _cell(row, 3, 'PERSEN'),
            'nilai_baru': _decimal(row, 4),
            'catatan': _cell(row, 5),
            'diubah_pada':
                row.length > 6 ? GoogleSheetsSync.dateText(row[6]) ?? now : now,
            'sync_status': 'SYNCED',
          },
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    if (feeDelta.isNotEmpty) {
      await _setCursor('RiwayatAdminFee', feeCursor + feeDelta.length);
    }

    final newestFee =
        await db.query('riwayat_admin', orderBy: 'diubah_pada DESC', limit: 1);
    if (newestFee.isNotEmpty) {
      final f = newestFee.first;
      await db.update(
          'pengaturan', {'mode': f['mode'], 'nilai': f['nilai_baru']},
          where: 'id=1');
    }
  }
}
