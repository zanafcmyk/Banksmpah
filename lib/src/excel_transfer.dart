part of '../main.dart';

class ExcelImportPlan {
  final customers = <Map<String, Object?>>[];
  final transactions = <Map<String, Object?>>[];
  final fees = <Map<String, Object?>>[];
  final errors = <String>[];

  static String _key(Object? value) => (value ?? '')
      .toString()
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]'), '');

  static Object? _value(xlsx.Data? cell) {
    final value = cell?.value;
    if (value is xlsx.IntCellValue) return value.value;
    if (value is xlsx.DoubleCellValue) return value.value;
    if (value is xlsx.DateTimeCellValue) return value.asDateTimeLocal();
    if (value is xlsx.DateCellValue) return value.asDateTimeLocal();
    if (value is xlsx.TextCellValue) return value.value.toString().trim();
    return value?.toString().trim();
  }

  static double? _number(Object? value) {
    final number = value is num
        ? value.toDouble()
        : double.tryParse((value ?? '').toString().replaceAll(',', '.'));
    return number != null && number.isFinite ? number : null;
  }

  static String? _date(Object? value) {
    if (value is DateTime) return value.toIso8601String();
    if (value is String) {
      final match =
          RegExp(r'^(\d{2})/(\d{2})/(\d{4})(?: (\d{2}):(\d{2}):(\d{2}))?$')
              .firstMatch(value.trim());
      if (match != null) {
        final day = int.parse(match.group(1)!);
        final month = int.parse(match.group(2)!);
        final year = int.parse(match.group(3)!);
        final date = DateTime(
            year,
            month,
            day,
            int.parse(match.group(4) ?? '0'),
            int.parse(match.group(5) ?? '0'),
            int.parse(match.group(6) ?? '0'));
        if (date.year == year && date.month == month && date.day == day) {
          return date.toIso8601String();
        }
        return null;
      }
    }
    return GoogleSheetsSync.dateText(value);
  }

  static bool _dateOnly(Object? value) =>
      value is String &&
      RegExp(r'^(?:\d{2}/\d{2}/\d{4}|\d{4}-\d{2}-\d{2})$')
          .hasMatch(value.trim());

  static ExcelImportPlan read(Uint8List bytes) {
    final workbook = xlsx.Excel.decodeBytes(bytes);
    final plan = ExcelImportPlan();
    final details = <String, List<WasteItem>>{};
    for (final entry in workbook.tables.entries) {
      if (_key(entry.key) != 'rinciansampah' || entry.value.rows.isEmpty) {
        continue;
      }
      final rows = entry.value.rows;
      final headers = rows.first.map((c) => _key(_value(c))).toList();
      for (final row in rows.skip(1)) {
        Object? field(String name) {
          final index = headers.indexOf(_key(name));
          return index >= 0 && index < row.length ? _value(row[index]) : null;
        }

        final number = (field('ID Transaksi') ?? '').toString().trim();
        final category = (field('Kategori Sampah') ?? '').toString().trim();
        final kg = _number(field('Berat (kg)'));
        final price = _number(field('Harga per Kg'));
        if (number.isEmpty || kg == null || price == null) continue;
        final item = WasteItem(category, kg, price);
        if (item.valid) (details[number] ??= []).add(item);
      }
    }
    for (final entry in workbook.tables.entries) {
      final title = _key(entry.key);
      if (!{'nasabah', 'transaksi', 'riwayatbiayaadmin'}.contains(title)) {
        continue;
      }
      final rows = entry.value.rows;
      if (rows.isEmpty) continue;
      final headers = rows.first.map((cell) => _key(_value(cell))).toList();
      for (var index = 1; index < rows.length; index++) {
        final row = rows[index];
        Object? field(List<String> names) {
          for (final name in names) {
            final i = headers.indexOf(_key(name));
            if (i >= 0 && i < row.length) return _value(row[i]);
          }
          return null;
        }

        String text(List<String> names) =>
            (field(names) ?? '').toString().trim();
        if (row.every((cell) => (_value(cell) ?? '').toString().isEmpty)) {
          continue;
        }
        try {
          final ref = text(['ID Sinkronisasi', '_sync_id']);
          if (title == 'nasabah') {
            final name = text(['Nama Nasabah', 'Nama']);
            if (name.isEmpty) throw const FormatException('Nama kosong');
            plan.customers.add({
              'ref': ref,
              'number': text(['ID']),
              'name': name,
              'date': _date(field(['Dibuat Pada', 'created_at'])) ??
                  DateTime.now().toIso8601String(),
            });
          } else if (title == 'transaksi') {
            final type = text(['Jenis Transaksi', 'Tipe']).toUpperCase();
            final status = text(['Status']).toUpperCase();
            final gross = _number(field(['Nominal Kotor', 'nominal_kotor']));
            final cut =
                _number(field(['Potongan Admin', 'potongan_admin'])) ?? 0;
            final dateValue = field(['Tanggal dan Waktu', 'tanggal_waktu']);
            final date = _date(dateValue);
            final name = text(['Nama Nasabah', 'nasabah_nama']);
            if (!{'SETOR', 'TARIK'}.contains(type) ||
                !{'', 'AKTIF', 'BATAL'}.contains(status) ||
                gross == null ||
                gross < 1 ||
                cut < 0 ||
                cut > gross ||
                date == null ||
                name.isEmpty) {
              throw const FormatException(
                  'Jenis, nama, nominal, status, atau tanggal tidak valid');
            }
            final kg = _number(field(['Berat (kg)', 'jumlah_kg'])) ?? 0;
            final percent =
                _number(field(['Persentase Admin', 'persen_admin'])) ?? 0;
            if (kg < 0 || percent < 0 || percent > 100) {
              throw const FormatException('Berat atau persentase tidak valid');
            }
            plan.transactions.add({
              'ref': ref,
              'customerRef':
                  text(['ID Sinkronisasi Nasabah', '_nasabah_sync_id']),
              'customerNumber': text(['ID Nasabah']),
              'name': name,
              'type': type,
              'status': status.isEmpty ? 'AKTIF' : status,
              'gross': gross.round(),
              'cut': cut.round(),
              'net': gross.round() - cut.round(),
              'kg': kg,
              'percent': percent,
              'date': date,
              'dateOnly': _dateOnly(dateValue),
              'note': text(['Catatan']),
              'device': text(['Perangkat Sumber']).isEmpty
                  ? 'Excel'
                  : text(['Perangkat Sumber']),
              'items': details[text(['ID'])] == null
                  ? text(['Rincian Sampah dan Harga per Kg'])
                  : jsonEncode(
                      details[text(['ID'])]!.map((i) => i.toJson()).toList()),
              'before': _number(field(['Saldo Sebelum']))?.round(),
              'after': _number(field(['Saldo Sesudah']))?.round(),
            });
          } else {
            final mode = text(['Mode Baru']).toUpperCase();
            final value = _number(field(['Nilai Baru']));
            final dateValue = field(['Diubah Pada']);
            final date = _date(dateValue);
            final oldMode = text(['Mode Sebelumnya']).toUpperCase();
            final oldValue = _number(field(['Nilai Sebelumnya']));
            if (!{'PERSEN', 'TUNAI'}.contains(mode) ||
                !{'PERSEN', 'TUNAI'}.contains(oldMode) ||
                value == null ||
                oldValue == null ||
                value < 0 ||
                oldValue < 0 ||
                (mode == 'PERSEN' && value > 100) ||
                date == null) {
              throw const FormatException('Riwayat admin tidak valid');
            }
            plan.fees.add({
              'ref': ref,
              'mode': mode,
              'value': value,
              'oldMode': oldMode,
              'oldValue': oldValue,
              'date': date,
              'dateOnly': _dateOnly(dateValue),
              'note': text(['Catatan'])
            });
          }
        } on FormatException catch (e) {
          plan.errors.add('${entry.key} baris ${index + 1} · ${e.message}');
        }
      }
    }
    if (plan.customers.isEmpty &&
        plan.transactions.isEmpty &&
        plan.fees.isEmpty) {
      throw const FormatException(
          'Tidak ada data yang dapat diimpor. Gunakan sheet Nasabah, Transaksi, atau Riwayat Biaya Admin.');
    }
    return plan;
  }
}

class ExcelTransfer {
  static String _displayDate(DateTime date) {
    final local = date.isUtc ? date.toLocal() : date;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.day)}/${two(local.month)}/${local.year}';
  }

  static xlsx.CellValue? _cell(Object? value) {
    if (value == null) return null;
    // Store the display date as text so Excel always shows the requested
    // format, even when its regional settings differ.
    if (value is DateTime) return xlsx.TextCellValue(_displayDate(value));
    if (value is int) return xlsx.IntCellValue(value);
    if (value is num) return xlsx.DoubleCellValue(value.toDouble());
    return xlsx.TextCellValue(value.toString());
  }

  static Future<Uint8List> export(Store store) async {
    final customers = await store.customers();
    final customerRows =
        await store.db.query('nasabah', orderBy: 'nama COLLATE NOCASE');
    final transactions = await store.db.query('transaksi',
        orderBy: 'nasabah_nama COLLATE NOCASE, tanggal_waktu, id');
    final fees =
        await store.db.query('riwayat_admin', orderBy: 'diubah_pada, id');
    final workbook = xlsx.Excel.createExcel();
    workbook.rename('Sheet1', 'Nasabah');
    final numbers = <String, String>{};
    DateTime? date(Object? value) {
      final text = GoogleSheetsSync.dateText(value);
      return text == null ? null : DateTime.parse(text);
    }

    void addSheet(
        String title, List<String> headers, Iterable<List<Object?>> rows) {
      final sheet = workbook[title];
      sheet.appendRow(headers.map(_cell).toList());
      var rowIndex = 1;
      for (final row in rows) {
        sheet.appendRow(row.map(_cell).toList());
        for (var column = 0; column < row.length; column++) {
          if (row[column] is num) {
            final label = headers[column];
            final money = label.startsWith('Total ') ||
                label.startsWith('Saldo ') ||
                label.startsWith('Nominal ') ||
                label.startsWith('Potongan ') ||
                label == 'Harga per Kg' ||
                label == 'Subtotal';
            if (money) {
              sheet
                      .cell(xlsx.CellIndex.indexByColumnRow(
                          columnIndex: column, rowIndex: rowIndex))
                      .cellStyle =
                  xlsx.CellStyle(
                      numberFormat:
                          xlsx.NumFormat.custom(formatCode: '"Rp" #,##0'));
            }
          }
        }
        rowIndex++;
      }
      for (var i = 0; i < headers.length; i++) {
        sheet
                .cell(xlsx.CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0))
                .cellStyle =
            xlsx.CellStyle(
                bold: true,
                backgroundColorHex: xlsx.ExcelColor.fromHexString('FF047857'),
                fontColorHex: xlsx.ExcelColor.white);
        sheet.setColumnWidth(i, max(16.0, min(38.0, headers[i].length + 4.0)));
      }
    }

    final byId = {for (final c in customers) c['id']: c};
    final people = <List<Object?>>[];
    for (var i = 0; i < customerRows.length; i++) {
      final c = customerRows[i];
      final number = GoogleSheetsSync.formatId(i + 1);
      numbers[c['id'] as String] = number;
      final totals = byId[c['id']]!;
      people.add([
        number,
        c['nama'],
        date(c['created_at']),
        date(c['created_at']),
        totals['setor'],
        totals['tarik'],
        totals['saldo'],
      ]);
    }
    addSheet(
        'Nasabah',
        const [
          'ID',
          'Nama Nasabah',
          'Dibuat Pada',
          'Diperbarui Pada',
          'Total Setoran',
          'Total Penarikan',
          'Saldo Saat Ini',
        ],
        people);
    addSheet('Transaksi', const [
      'ID',
      'Jenis Transaksi',
      'ID Nasabah',
      'Nama Nasabah',
      'Berat (kg)',
      'Nominal Kotor',
      'Persentase Admin',
      'Potongan Admin',
      'Total Bersih',
      'Status',
      'Catatan',
      'Tanggal dan Waktu',
      'Perangkat Sumber',
      'Kategori Sampah',
      'Saldo Sebelum',
      'Saldo Sesudah',
    ], [
      for (var i = 0; i < transactions.length; i++)
        [
          GoogleSheetsSync.formatId(i + 1),
          transactions[i]['tipe'],
          numbers[transactions[i]['nasabah_id']],
          transactions[i]['nasabah_nama'],
          transactions[i]['jumlah_kg'],
          transactions[i]['nominal_kotor'],
          transactions[i]['persen_admin'],
          transactions[i]['potongan_admin'],
          transactions[i]['total_bersih'],
          transactions[i]['status'],
          transactions[i]['catatan'],
          date(transactions[i]['tanggal_waktu']),
          transactions[i]['source_device'],
          WasteItem.decode(transactions[i]['rincian_sampah'])
              .map((i) => i.category)
              .join(', '),
          transactions[i]['saldo_sebelum'],
          transactions[i]['saldo_sesudah'],
        ]
    ]);
    addSheet('Rincian Sampah', const [
      'ID Transaksi',
      'Kategori Sampah',
      'Berat (kg)',
      'Harga per Kg',
      'Subtotal',
    ], [
      for (var i = 0; i < transactions.length; i++)
        for (final item in WasteItem.decode(transactions[i]['rincian_sampah']))
          [
            GoogleSheetsSync.formatId(i + 1),
            item.category,
            item.kg,
            item.price,
            item.subtotal
          ],
    ]);
    addSheet('Riwayat Biaya Admin', const [
      'ID',
      'Mode Sebelumnya',
      'Nilai Sebelumnya',
      'Mode Baru',
      'Nilai Baru',
      'Catatan',
      'Diubah Pada',
      'Perangkat Sumber',
    ], [
      for (var i = 0; i < fees.length; i++)
        [
          GoogleSheetsSync.formatId(i + 1),
          fees[i]['mode_lama'],
          fees[i]['nilai_lama'],
          fees[i]['mode'],
          fees[i]['nilai_baru'],
          fees[i]['catatan'],
          date(fees[i]['diubah_pada']),
          'Excel',
        ]
    ]);
    final bytes = workbook.encode();
    if (bytes == null) throw Exception('Gagal membuat berkas Excel.');
    final result = Uint8List.fromList(bytes);
    final check = xlsx.Excel.decodeBytes(result);
    const dateColumns = {
      'Nasabah': [2, 3],
      'Transaksi': [11],
      'Riwayat Biaya Admin': [6],
    };
    for (final entry in check.tables.entries) {
      final rows = entry.value.rows;
      if (rows.isEmpty) continue;
      for (final cell in rows.first) {
        final header = (cell?.value?.toString() ?? '').toLowerCase();
        if (header.contains('sync_id') || header.contains('sinkronisasi')) {
          throw Exception('Kolom internal ditemukan pada hasil Excel.');
        }
      }
      for (final row in rows.skip(1)) {
        for (final column in dateColumns[entry.key] ?? const <int>[]) {
          final value = column < row.length ? row[column]?.value : null;
          if (value != null && value is! xlsx.TextCellValue) {
            throw Exception('Format tanggal Excel tidak sesuai.');
          }
        }
      }
    }
    return result;
  }
}

extension ExcelStore on Store {
  Future<Map<String, int>> importExcel(ExcelImportPlan plan) =>
      db.transaction((tx) async {
        var customerCount = 0, transactionCount = 0, feeCount = 0;
        final byRef = <String, String>{};
        final byNumber = <String, String>{};

        Future<String> customer(String name, String ref, {String? date}) async {
          if (ref.isNotEmpty) {
            final rows = await tx.query('nasabah',
                where: 'id=?', whereArgs: [ref], limit: 1);
            if (rows.isNotEmpty) return rows.first['id'] as String;
          }
          final matches = await tx.query('nasabah',
              where: 'nama=?', whereArgs: [name], limit: 1);
          if (matches.isNotEmpty) return matches.first['id'] as String;
          final id = ref.isEmpty ? newId() : ref;
          await tx.insert('nasabah', {
            'id': id,
            'nama': name,
            'created_at': date ?? DateTime.now().toIso8601String(),
            'sync_status': 'PENDING',
          });
          customerCount++;
          return id;
        }

        for (final row in plan.customers) {
          final ref = row['ref'] as String;
          final id = await customer(row['name'] as String, ref,
              date: row['date'] as String);
          if (ref.isNotEmpty) byRef[ref] = id;
          final number = row['number'] as String;
          if (number.isNotEmpty) byNumber[number] = id;
        }

        final ordered = [
          ...plan.transactions
        ]..sort((a, b) => (a['date'] as String).compareTo(b['date'] as String));
        final transactionDays = <String, int>{};
        for (final row in ordered) {
          final ref = row['ref'] as String;
          final existing = ref.isEmpty
              ? <Map<String, Object?>>[]
              : await tx.query('transaksi',
                  where: 'id=?', whereArgs: [ref], limit: 1);
          if (existing.isNotEmpty) continue;
          final name = row['name'] as String;
          final customerRef = row['customerRef'] as String;
          final number = row['customerNumber'] as String;
          final id = byRef[customerRef] ??
              byNumber[number] ??
              await customer(name, customerRef);
          final customerRow = (await tx.query('nasabah',
                  where: 'id=?', whereArgs: [id], limit: 1))
              .first;
          final type = row['type'] as String;
          final gross = row['gross'] as int;
          final date = row['date'] as String;
          if (ref.isEmpty && row['dateOnly'] == true) {
            final day = date.substring(0, 10);
            final key = jsonEncode([id, type, day, gross]);
            final occurrence = (transactionDays[key] ?? 0) + 1;
            transactionDays[key] = occurrence;
            final matches = await tx.query('transaksi',
                columns: ['id'],
                where:
                    'nasabah_id=? AND tipe=? AND substr(tanggal_waktu,1,10)=? AND nominal_kotor=?',
                whereArgs: [id, type, day, gross]);
            if (matches.length >= occurrence) continue;
          } else if (ref.isEmpty) {
            final duplicate = await tx.query('transaksi',
                where:
                    'nasabah_id=? AND tipe=? AND substr(tanggal_waktu,1,19)=? AND nominal_kotor=?',
                whereArgs: [id, type, date.substring(0, 19), gross],
                limit: 1);
            if (duplicate.isNotEmpty) continue;
          }
          final previous = (await tx.rawQuery('''SELECT COALESCE(SUM(CASE
            WHEN tipe='SETOR' THEN total_bersih WHEN tipe='TARIK' THEN -total_bersih
            ELSE 0 END),0) saldo FROM transaksi
            WHERE nasabah_id=? AND status='AKTIF' AND tanggal_waktu<=?''',
                  [id, date]))
              .first['saldo'] as num;
          final before = row['before'] as int? ?? previous.round();
          final net = row['net'] as int;
          final after = row['after'] as int? ??
              before +
                  (row['status'] == 'BATAL'
                      ? 0
                      : type == 'SETOR'
                          ? net
                          : -net);
          await tx.insert('transaksi', {
            'id': ref.isEmpty ? newId() : ref,
            'tipe': type,
            'nasabah_id': id,
            'nasabah_nama': customerRow['nama'],
            'jumlah_kg': row['kg'],
            'nominal_kotor': gross,
            'persen_admin': row['percent'],
            'potongan_admin': row['cut'],
            'total_bersih': net,
            'status': row['status'],
            'catatan': row['note'],
            'tanggal_waktu': date,
            'source_device': row['device'],
            'rincian_sampah': row['items'],
            'saldo_sebelum': before,
            'saldo_sesudah': after,
            'sync_status': 'PENDING',
          });
          transactionCount++;
        }

        final feeDays = <String, int>{};
        for (final row in plan.fees) {
          final ref = row['ref'] as String;
          if (ref.isEmpty && row['dateOnly'] == true) {
            final day = (row['date'] as String).substring(0, 10);
            final key = jsonEncode([day, row['mode'], row['value']]);
            final occurrence = (feeDays[key] ?? 0) + 1;
            feeDays[key] = occurrence;
            final matches = await tx.query('riwayat_admin',
                columns: ['id'],
                where: 'substr(diubah_pada,1,10)=? AND mode=? AND nilai_baru=?',
                whereArgs: [day, row['mode'], row['value']]);
            if (matches.length >= occurrence) continue;
          } else {
            final duplicate = await tx.query('riwayat_admin',
                where: ref.isEmpty
                    ? 'substr(diubah_pada,1,19)=? AND mode=? AND nilai_baru=?'
                    : 'id=?',
                whereArgs: ref.isEmpty
                    ? [
                        (row['date'] as String).substring(0, 19),
                        row['mode'],
                        row['value']
                      ]
                    : [ref],
                limit: 1);
            if (duplicate.isNotEmpty) continue;
          }
          await tx.insert('riwayat_admin', {
            'id': ref.isEmpty ? newId() : ref,
            'mode': row['mode'],
            'mode_lama': row['oldMode'],
            'nilai_lama': row['oldValue'],
            'nilai_baru': row['value'],
            'catatan': row['note'],
            'diubah_pada': row['date'],
            'sync_status': 'PENDING',
          });
          feeCount++;
        }
        if (feeCount > 0) {
          final newest = (await tx.query('riwayat_admin',
                  orderBy: 'diubah_pada DESC', limit: 1))
              .first;
          await tx.update(
              'pengaturan',
              {
                'mode': newest['mode'],
                'nilai': newest['nilai_baru'],
              },
              where: 'id=1');
        }
        return {
          'nasabah': customerCount,
          'transaksi': transactionCount,
          'admin': feeCount
        };
      });
}
