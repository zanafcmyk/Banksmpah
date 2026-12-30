import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class SpreadsheetInfo {
  const SpreadsheetInfo({required this.id, required this.url});
  final String id;
  final String url;
}

/// Thin REST client for the Drive v3 and Sheets v4 APIs.
/// The token is short-lived; request a fresh one from google_sign_in before
/// starting each sync operation.
class GoogleSheetsSync {
  GoogleSheetsSync(this.accessToken, {http.Client? client})
      : _client = client ?? http.Client();
  final String accessToken;
  final http.Client _client;

  static const databaseName = 'Database Bank Sampah';
  static const feeSheet = 'Riwayat Biaya Admin';
  static const appProperty = 'banksampah_db';
  static const _driveMime = 'application/vnd.google-apps.spreadsheet';
  static const customerHeaders = [
    'ID',
    'Nama Nasabah',
    'Dibuat Pada',
    'Diperbarui Pada',
    'Total Setoran',
    'Total Penarikan',
    'Saldo Saat Ini',
    '_sync_id'
  ];
  static const transactionHeaders = [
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
    'Disinkronkan Pada',
    '_sync_id',
    '_nasabah_sync_id',
    'Rincian Sampah',
    'Rincian Sampah dan Harga per Kg',
    'Saldo Sebelum',
    'Saldo Sesudah'
  ];
  static const feeHeaders = [
    'ID',
    'Mode Sebelumnya',
    'Nilai Sebelumnya',
    'Mode Baru',
    'Nilai Baru',
    'Catatan',
    'Diubah Pada',
    'Perangkat Sumber',
    'Disinkronkan Pada',
    '_sync_id'
  ];
  static String formatId(Object? id) =>
      (int.tryParse(id?.toString() ?? '') ?? 0).toString().padLeft(3, '0');

  static String? dateText(Object? value) {
    if (value == null) return null;
    final serial = value is num ? value : double.tryParse(value.toString());
    if (serial != null && serial >= 1 && serial < 2958466) {
      final date = DateTime.utc(1899, 12, 30)
          .add(Duration(milliseconds: (serial * 86400000).round()));
      return DateTime(date.year, date.month, date.day, date.hour, date.minute,
              date.second, date.millisecond, date.microsecond)
          .toIso8601String();
    }
    return DateTime.tryParse(value.toString())?.toIso8601String();
  }

  static Object? dateSerial(Object? value) {
    final text = dateText(value);
    if (text == null) return value;
    var date = DateTime.parse(text);
    if (date.isUtc) date = date.toLocal();
    final wallTime = DateTime.utc(date.year, date.month, date.day, date.hour,
        date.minute, date.second, date.millisecond, date.microsecond);
    return wallTime.difference(DateTime.utc(1899, 12, 30)).inMicroseconds /
        86400000000;
  }

  static String wasteDetails(Object? value) {
    if (value is! String || value.isEmpty) return '';
    try {
      final rows = jsonDecode(value) as List<dynamic>;
      String number(num n) {
        final text = n.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
        final parts = text.split('.');
        final whole =
            parts.first.replaceAll(RegExp(r'\B(?=(\d{3})+(?!\d))'), '.');
        return parts.length == 1 ? whole : '$whole,${parts[1]}';
      }

      return rows.map((row) {
        final kg = row['kg'] as num;
        final price = row['harga'] as num;
        return '${row['kategori']}: ${number(kg)} kg × Rp ${number(price)}/kg';
      }).join(' • ');
    } catch (_) {
      return '';
    }
  }

  Map<String, String> get _headers => {
        'Authorization': 'Bearer $accessToken',
        'Content-Type': 'application/json',
      };

  String _cell(List<Object?> row, int index, [String fallback = '']) =>
      index < row.length ? (row[index]?.toString() ?? fallback) : fallback;

  Future<Map<String, dynamic>> _decode(http.Response response) async {
    final body = response.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message =
          (body['error'] as Map<String, dynamic>?)?['message'] ?? response.body;
      throw Exception('Google API ${response.statusCode}: $message');
    }
    return body;
  }

  Future<SpreadsheetInfo> ensureDatabase({String? preferredId}) async {
    if (preferredId != null && preferredId.isNotEmpty) {
      try {
        await _ensureTabs(preferredId);
        return SpreadsheetInfo(
            id: preferredId,
            url: 'https://docs.google.com/spreadsheets/d/$preferredId');
      } catch (_) {
        // The saved file may have been removed or access may have changed.
        // Fall through to Drive discovery before creating anything new.
      }
    }
    final query = "mimeType='$_driveMime' and trashed=false and "
        "(appProperties has { key='app' and value='banksampah_db' } "
        "or name='$databaseName' or name='Database_Bank_Sampah')";
    final driveUri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': query,
      'pageSize': '100',
      'orderBy': 'createdTime asc',
      'fields': 'files(id,name,webViewLink,mimeType,appProperties,createdTime)',
      'spaces': 'drive',
    });
    final found = await _decode(await _client.get(driveUri, headers: _headers));
    final files = (found['files'] as List<dynamic>? ?? []);
    final candidates = files.whereType<Map<String, dynamic>>().toList()
      ..sort((a, b) {
        final aTagged = (a['appProperties'] as Map<String, dynamic>?)?['app'] ==
            appProperty;
        final bTagged = (b['appProperties'] as Map<String, dynamic>?)?['app'] ==
            appProperty;
        if (aTagged != bTagged) return aTagged ? -1 : 1;
        return (a['createdTime'] as String? ?? '')
            .compareTo(b['createdTime'] as String? ?? '');
      });
    for (final item in candidates) {
      if (item['mimeType'] == _driveMime) {
        final id = item['id'] as String;
        final appProperties =
            item['appProperties'] as Map<String, dynamic>? ?? {};
        final needsTag = appProperties['app'] != appProperty;
        if (item['name'] != databaseName || needsTag) {
          final properties = Map<String, Object?>.from(appProperties)
            ..['app'] = appProperty;
          await _decode(await _client.patch(
            Uri.https('www.googleapis.com', '/drive/v3/files/$id',
                {'fields': 'id,name,appProperties'}),
            headers: _headers,
            body:
                jsonEncode({'name': databaseName, 'appProperties': properties}),
          ));
        }
        await _ensureTabs(id);
        return SpreadsheetInfo(
            id: id,
            url: (item['webViewLink'] as String?) ??
                'https://docs.google.com/spreadsheets/d/$id');
      }
    }

    final created = await _decode(await _client.post(
      Uri.https('sheets.googleapis.com', '/v4/spreadsheets'),
      headers: _headers,
      body: jsonEncode({
        'properties': {'title': databaseName},
        'sheets': [
          {
            'properties': {'title': 'Nasabah'}
          },
          {
            'properties': {'title': 'Transaksi'}
          },
          {
            'properties': {'title': feeSheet}
          },
        ],
      }),
    ));
    final id = created['spreadsheetId'] as String;
    await _decode(await _client.patch(
      Uri.https('www.googleapis.com', '/drive/v3/files/$id',
          {'fields': 'id,appProperties'}),
      headers: _headers,
      body: jsonEncode({
        'appProperties': {'app': appProperty}
      }),
    ));
    await _writeInitialHeaders(id);
    await _ensureAlphabeticalViews(id);
    return SpreadsheetInfo(
        id: id,
        url: (created['spreadsheetUrl'] as String?) ??
            'https://docs.google.com/spreadsheets/d/$id');
  }

  Future<void> _ensureTabs(String id) async {
    final uri = Uri.https('sheets.googleapis.com', '/v4/spreadsheets/$id', {
      'fields': 'spreadsheetId,sheets.properties.title',
    });
    final body = await _decode(await _client.get(uri, headers: _headers));
    final sheets = (body['sheets'] as List<dynamic>? ?? []);
    final names = sheets
        .map(
            (s) => (s as Map<String, dynamic>)['properties']['title'] as String)
        .toSet();
    final legacyFeeTab = sheets
        .cast<Map<String, dynamic>>()
        .where((s) => s['properties']['title'] == 'RiwayatAdminFee')
        .toList();
    if (legacyFeeTab.isNotEmpty && !names.contains(feeSheet)) {
      await _decode(await _client.post(
          Uri.https(
              'sheets.googleapis.com', '/v4/spreadsheets/$id:batchUpdate'),
          headers: _headers,
          body: jsonEncode({
            'requests': [
              {
                'updateSheetProperties': {
                  'properties': {
                    'sheetId': legacyFeeTab.first['properties']['sheetId'],
                    'title': feeSheet
                  },
                  'fields': 'title',
                }
              }
            ]
          })));
      names.remove('RiwayatAdminFee');
      names.add(feeSheet);
    }
    final missing = ['Nasabah', 'Transaksi', feeSheet]
        .where((name) => !names.contains(name))
        .toList();
    if (missing.isNotEmpty) {
      final requests = missing
          .map((title) => {
                'addSheet': {
                  'properties': {'title': title}
                }
              })
          .toList();
      await _decode(await _client.post(
          Uri.https(
              'sheets.googleapis.com', '/v4/spreadsheets/$id:batchUpdate'),
          headers: _headers,
          body: jsonEncode({'requests': requests})));
    }
    final nasabah = await values(id, 'Nasabah!A1:A1');
    if (nasabah.isEmpty) {
      await _writeInitialHeaders(id);
    } else {
      final missingHeaders = <Map<String, Object?>>[];
      final transactionHeader = await values(id, 'Transaksi!A1:A1');
      if (transactionHeader.isEmpty) {
        missingHeaders.add({
          'range': 'Transaksi!A1:T1',
          'values': [
            [
              ...transactionHeaders,
            ]
          ]
        });
      }
      final feeHeader = await values(id, "'$feeSheet'!A1:A1");
      if (feeHeader.isEmpty) {
        missingHeaders.add({
          'range': "'$feeSheet'!A1:J1",
          'values': [
            [
              ...feeHeaders,
            ]
          ]
        });
      }
      await batchUpdateValues(id, missingHeaders);
      await _migrateNumericIds(id);
      await _writeLocalizedHeaders(id);
      await _formatAndHideTechnicalColumns(id);
    }
    await _tidyExistingTables(id);
    await _ensureAlphabeticalViews(id);
  }

  Future<void> _tidyExistingTables(String id) async {
    final updates = <Map<String, Object?>>[];
    void dateUpdate(String title, int row, String column, Object? value) {
      if (value is! String || dateText(value) == null) return;
      updates.add({
        'range': "'$title'!$column$row",
        'values': [
          [dateSerial(value)]
        ],
      });
    }

    final customers = await values(id, 'Nasabah!A2:H');
    for (var i = 0; i < customers.length; i++) {
      final row = customers[i];
      if (row.length > 2) dateUpdate('Nasabah', i + 2, 'C', row[2]);
      if (row.length > 3) dateUpdate('Nasabah', i + 2, 'D', row[3]);
    }
    final transactions = await values(id, 'Transaksi!A2:T');
    for (var i = 0; i < transactions.length; i++) {
      final row = transactions[i];
      if (row.length > 11) dateUpdate('Transaksi', i + 2, 'L', row[11]);
      if (row.length > 13) dateUpdate('Transaksi', i + 2, 'N', row[13]);
      if (row.length > 17) {
        final details = wasteDetails(row[17]);
        if (details.isNotEmpty && (row.length <= 16 || row[16] != details)) {
          updates.add({
            'range': 'Transaksi!Q${i + 2}',
            'values': [
              [details]
            ],
          });
        }
      }
    }
    final fees = await values(id, "'$feeSheet'!A2:J");
    for (var i = 0; i < fees.length; i++) {
      final row = fees[i];
      if (row.length > 6) dateUpdate(feeSheet, i + 2, 'G', row[6]);
      if (row.length > 8) dateUpdate(feeSheet, i + 2, 'I', row[8]);
    }
    await batchUpdateValues(id, updates);
  }

  Future<void> _ensureAlphabeticalViews(String id) async {
    final endpoint =
        Uri.https('sheets.googleapis.com', '/v4/spreadsheets/$id:batchUpdate');
    final metadata = await _decode(await _client.get(
      Uri.https('sheets.googleapis.com', '/v4/spreadsheets/$id', {
        'fields': 'sheets.properties(title,sheetId)',
      }),
      headers: _headers,
    ));
    final sheetIds = <String, int>{};
    for (final sheet in metadata['sheets'] as List<dynamic>? ?? []) {
      final properties =
          (sheet as Map<String, dynamic>)['properties'] as Map<String, dynamic>;
      sheetIds[properties['title'] as String] =
          (properties['sheetId'] as num).toInt();
    }
    const titles = ['Daftar Nasabah A-Z', 'Daftar Transaksi A-Z'];
    final missing =
        titles.where((title) => !sheetIds.containsKey(title)).toList();
    if (missing.isNotEmpty) {
      final result = await _decode(await _client.post(endpoint,
          headers: _headers,
          body: jsonEncode({
            'requests': [
              for (final title in missing)
                {
                  'addSheet': {
                    'properties': {'title': title}
                  }
                }
            ]
          })));
      final replies = result['replies'] as List<dynamic>;
      for (var i = 0; i < missing.length; i++) {
        final properties = replies[i]['addSheet']['properties'];
        sheetIds[missing[i]] = (properties['sheetId'] as num).toInt();
      }
    }
    final headers = <List<String>>[
      customerHeaders.take(7).toList(),
      [
        ...transactionHeaders.take(13),
        transactionHeaders[16],
        ...transactionHeaders.skip(18),
      ],
    ];
    const formulas = [
      '=IFERROR(SORT(FILTER(Nasabah!A2:G,Nasabah!B2:B<>""),2,TRUE),"")',
      '=IFERROR(CHOOSECOLS(SORT(FILTER(Transaksi!A2:T,Transaksi!D2:D<>""),4,TRUE),1,2,3,4,5,6,7,8,9,10,11,12,13,17,19,20),"")',
    ];
    for (var i = 0; i < titles.length; i++) {
      final title = titles[i];
      // Preserve any existing contents in a user-created sheet of the same name.
      if ((await values(id, "'$title'!A1:A1")).isNotEmpty) {
        if (i == 1) {
          final oldHeaders = await values(id, "'$title'!O1:R1");
          if (oldHeaders.isNotEmpty &&
              oldHeaders.first.contains('Rincian Sampah dan Harga per Kg')) {
            await update(
                id,
                "'$title'!A1",
                [
                  headers[i],
                  [formulas[i]]
                ],
                valueInputOption: 'USER_ENTERED');
          }
        }
        continue;
      }
      await update(
          id,
          "'$title'!A1",
          [
            headers[i],
            [formulas[i]]
          ],
          valueInputOption: 'USER_ENTERED');
      final sheetId = sheetIds[title]!;
      await _decode(await _client.post(endpoint,
          headers: _headers,
          body: jsonEncode({
            'requests': [
              {
                'updateSheetProperties': {
                  'properties': {
                    'sheetId': sheetId,
                    'gridProperties': {'frozenRowCount': 1}
                  },
                  'fields': 'gridProperties.frozenRowCount'
                }
              },
              {
                'repeatCell': {
                  'range': {
                    'sheetId': sheetId,
                    'startRowIndex': 0,
                    'endRowIndex': 1,
                    'startColumnIndex': 0,
                    'endColumnIndex': headers[i].length
                  },
                  'cell': {
                    'userEnteredFormat': {
                      'backgroundColor': {
                        'red': 0.02,
                        'green': 0.47,
                        'blue': 0.34
                      },
                      'textFormat': {
                        'bold': true,
                        'foregroundColor': {'red': 1, 'green': 1, 'blue': 1}
                      },
                      'wrapStrategy': 'WRAP'
                    }
                  },
                  'fields': 'userEnteredFormat'
                }
              },
              {
                'autoResizeDimensions': {
                  'dimensions': {
                    'sheetId': sheetId,
                    'dimension': 'COLUMNS',
                    'startIndex': 0,
                    'endIndex': headers[i].length
                  }
                }
              }
            ]
          })));
    }
    await _decode(await _client.post(endpoint,
        headers: _headers,
        body: jsonEncode({
          'requests': [
            for (final (title, start, end) in [
              (titles[0], 2, 4),
              (titles[1], 11, 12)
            ])
              {
                'repeatCell': {
                  'range': {
                    'sheetId': sheetIds[title],
                    'startRowIndex': 1,
                    'startColumnIndex': start,
                    'endColumnIndex': end,
                  },
                  'cell': {
                    'userEnteredFormat': {
                      'numberFormat': {
                        'type': 'DATE_TIME',
                        'pattern': 'dd/mm/yyyy hh:mm:ss'
                      }
                    }
                  },
                  'fields': 'userEnteredFormat.numberFormat',
                }
              }
          ]
        })));
  }

  Future<void> _writeInitialHeaders(String id) async {
    await _decode(await _client.post(
      Uri.https(
          'sheets.googleapis.com', '/v4/spreadsheets/$id/values:batchUpdate'),
      headers: _headers,
      body: jsonEncode({
        'valueInputOption': 'USER_ENTERED',
        'data': [
          {
            'range': 'Nasabah!A1:H1',
            'values': [customerHeaders]
          },
          {
            'range': 'Transaksi!A1:T1',
            'values': [transactionHeaders]
          },
          {
            'range': "'$feeSheet'!A1:J1",
            'values': [feeHeaders]
          },
        ],
      }),
    ));
    await _formatAndHideTechnicalColumns(id);
  }

  Future<void> _writeLocalizedHeaders(String id) => batchUpdateValues(id, [
        {
          'range': 'Nasabah!A1:H1',
          'values': [customerHeaders]
        },
        {
          'range': 'Transaksi!A1:T1',
          'values': [transactionHeaders]
        },
        {
          'range': "'$feeSheet'!A1:J1",
          'values': [feeHeaders]
        },
      ]);

  Future<void> _migrateNumericIds(String id) async {
    final updates = <Map<String, Object?>>[];
    final formulaUpdates = <Map<String, Object?>>[];
    final customerRows = await values(id, 'Nasabah!A1:H');
    final customersHaveSyncIds = customerRows.isNotEmpty &&
        {'_sync_id', 'ID Sinkronisasi'}.contains(_cell(customerRows.first, 7));
    final customerIdBySyncId = <String, String>{};

    if (customersHaveSyncIds) {
      for (var i = 1; i < customerRows.length; i++) {
        final syncId = _cell(customerRows[i], 7);
        if (syncId.isEmpty) continue;
        var numberId = int.tryParse(_cell(customerRows[i], 0));
        final paddedId = formatId(numberId ?? i);
        if (numberId == null ||
            numberId < 1 ||
            _cell(customerRows[i], 0) != paddedId) {
          numberId = numberId == null || numberId < 1 ? i : numberId;
          updates.add({
            'range': 'Nasabah!A${i + 1}',
            'values': [
              [formatId(numberId)]
            ]
          });
        }
        customerIdBySyncId[syncId] = formatId(numberId);
        if (_cell(customerRows[i], 4).isEmpty) {
          final rowNumber = i + 1;
          formulaUpdates.add({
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
      }
    } else if (customerRows.isNotEmpty) {
      final syncIds = <List<Object?>>[
        ['ID Sinkronisasi']
      ];
      final numberIds = <List<Object?>>[];
      for (var i = 1; i < customerRows.length; i++) {
        final oldId = _cell(customerRows[i], 0);
        syncIds.add([oldId]);
        final hasData = customerRows[i]
            .any((cell) => cell != null && cell.toString().isNotEmpty);
        numberIds.add([hasData ? formatId(i) : null]);
        if (oldId.isNotEmpty) customerIdBySyncId[oldId] = formatId(i);
      }
      updates.add(
          {'range': 'Nasabah!H1:H${customerRows.length}', 'values': syncIds});
      if (numberIds.isNotEmpty) {
        updates.add({
          'range': 'Nasabah!A2:A${customerRows.length}',
          'values': numberIds
        });
      }
    }

    final transactionRows = await values(id, 'Transaksi!A1:P');
    final transactionsHaveSyncIds = transactionRows.isNotEmpty &&
        {'_sync_id', 'ID Sinkronisasi'}
            .contains(_cell(transactionRows.first, 14)) &&
        {'_nasabah_sync_id', 'ID Sinkronisasi Nasabah'}
            .contains(_cell(transactionRows.first, 15));
    if (!transactionsHaveSyncIds && transactionRows.isNotEmpty) {
      final transactionSyncIds = <List<Object?>>[
        ['ID Sinkronisasi', 'ID Sinkronisasi Nasabah']
      ];
      final transactionNumberIds = <List<Object?>>[];
      final customerNumberIds = <List<Object?>>[];
      for (var i = 1; i < transactionRows.length; i++) {
        final oldId = _cell(transactionRows[i], 0);
        final oldCustomerId = _cell(transactionRows[i], 2);
        final numberCustomerId = customerIdBySyncId[oldCustomerId];
        final hasData = transactionRows[i]
            .any((cell) => cell != null && cell.toString().isNotEmpty);
        if (hasData && oldCustomerId.isNotEmpty && numberCustomerId == null) {
          throw Exception(
              'ID transaksi belum dapat dimigrasikan: nasabah terkait tidak ditemukan.');
        }
        transactionSyncIds.add([oldId, oldCustomerId]);
        transactionNumberIds.add([hasData ? formatId(i) : null]);
        customerNumberIds.add([numberCustomerId]);
      }
      updates.add({
        'range': 'Transaksi!O1:P${transactionRows.length}',
        'values': transactionSyncIds
      });
      if (transactionNumberIds.isNotEmpty) {
        updates.add({
          'range': 'Transaksi!A2:A${transactionRows.length}',
          'values': transactionNumberIds
        });
        updates.add({
          'range': 'Transaksi!C2:C${transactionRows.length}',
          'values': customerNumberIds
        });
      }
    } else {
      for (var i = 1; i < transactionRows.length; i++) {
        final syncId = _cell(transactionRows[i], 14);
        final customerSyncId = _cell(transactionRows[i], 15);
        if (syncId.isNotEmpty &&
            customerSyncId.isNotEmpty &&
            !customerIdBySyncId.containsKey(customerSyncId)) {
          throw Exception(
              'ID transaksi belum dapat dimigrasikan: nasabah terkait tidak ditemukan.');
        }
        final numberId = int.tryParse(_cell(transactionRows[i], 0));
        if (syncId.isNotEmpty &&
            (numberId == null ||
                numberId < 1 ||
                _cell(transactionRows[i], 0) != formatId(numberId))) {
          updates.add({
            'range': 'Transaksi!A${i + 1}',
            'values': [
              [formatId(numberId == null || numberId < 1 ? i : numberId)]
            ]
          });
        }
        final numberCustomerId = customerIdBySyncId[customerSyncId];
        final currentCustomerId = _cell(transactionRows[i], 2);
        if (numberCustomerId != null && currentCustomerId != numberCustomerId) {
          updates.add({
            'range': 'Transaksi!C${i + 1}',
            'values': [
              [numberCustomerId]
            ]
          });
        }
      }
    }

    final feeRows = await values(id, "'$feeSheet'!A1:J");
    final feesHaveSyncIds = feeRows.isNotEmpty &&
        {'_sync_id', 'ID Sinkronisasi'}.contains(_cell(feeRows.first, 9));
    if (!feesHaveSyncIds && feeRows.isNotEmpty) {
      final feeSyncIds = <List<Object?>>[
        ['ID Sinkronisasi']
      ];
      final feeNumberIds = <List<Object?>>[];
      for (var i = 1; i < feeRows.length; i++) {
        feeSyncIds.add([_cell(feeRows[i], 0)]);
        final hasData = feeRows[i]
            .any((cell) => cell != null && cell.toString().isNotEmpty);
        feeNumberIds.add([hasData ? formatId(i) : null]);
      }
      updates.add(
          {'range': "'$feeSheet'!J1:J${feeRows.length}", 'values': feeSyncIds});
      if (feeNumberIds.isNotEmpty) {
        updates.add({
          'range': "'$feeSheet'!A2:A${feeRows.length}",
          'values': feeNumberIds
        });
      }
    } else {
      for (var i = 1; i < feeRows.length; i++) {
        final syncId = _cell(feeRows[i], 9);
        final numberId = int.tryParse(_cell(feeRows[i], 0));
        if (syncId.isNotEmpty &&
            (numberId == null ||
                numberId < 1 ||
                _cell(feeRows[i], 0) != formatId(numberId))) {
          updates.add({
            'range': "'$feeSheet'!A${i + 1}",
            'values': [
              [formatId(numberId == null || numberId < 1 ? i : numberId)]
            ]
          });
        }
      }
    }

    if (updates.isNotEmpty) await batchUpdateValues(id, updates);
    if (formulaUpdates.isNotEmpty) {
      await batchUpdateValues(id, formulaUpdates,
          valueInputOption: 'USER_ENTERED');
    }
  }

  Future<void> _formatAndHideTechnicalColumns(String id) async {
    final body = await _decode(await _client.get(
        Uri.https(
          'sheets.googleapis.com',
          '/v4/spreadsheets/$id',
          {'fields': 'sheets.properties(sheetId,title)'},
        ),
        headers: _headers));
    final sheetIds = <String, int>{};
    for (final item in (body['sheets'] as List<dynamic>? ?? [])) {
      final properties =
          (item as Map<String, dynamic>)['properties'] as Map<String, dynamic>;
      sheetIds[properties['title'] as String] =
          (properties['sheetId'] as num).toInt();
    }
    final columns = <(String, int, int)>[
      ('Nasabah', 7, 8),
      ('Transaksi', 13, 16),
      ('Transaksi', 17, 18),
      (feeSheet, 8, 10),
    ];
    final requests = <Map<String, Object?>>[];
    for (final (title, start, end) in columns) {
      final sheetId = sheetIds[title];
      if (sheetId == null) continue;
      requests.add({
        'updateDimensionProperties': {
          'range': {
            'sheetId': sheetId,
            'dimension': 'COLUMNS',
            'startIndex': start,
            'endIndex': end
          },
          'properties': {'hiddenByUser': true},
          'fields': 'hiddenByUser',
        }
      });
    }
    void formatColumn(
        String title, int start, int end, String type, String pattern) {
      final sheetId = sheetIds[title];
      if (sheetId == null) return;
      requests.add({
        'repeatCell': {
          'range': {
            'sheetId': sheetId,
            'startRowIndex': 1,
            'startColumnIndex': start,
            'endColumnIndex': end
          },
          'cell': {
            'userEnteredFormat': {
              'numberFormat': {'type': type, 'pattern': pattern}
            }
          },
          'fields': 'userEnteredFormat.numberFormat',
        }
      });
    }

    formatColumn('Nasabah', 0, 1, 'TEXT', '@');
    formatColumn('Nasabah', 2, 4, 'DATE_TIME', 'dd/mm/yyyy hh:mm:ss');
    formatColumn('Nasabah', 4, 7, 'CURRENCY', '"Rp" #,##0');
    formatColumn('Transaksi', 0, 1, 'TEXT', '@');
    formatColumn('Transaksi', 2, 3, 'TEXT', '@');
    formatColumn('Transaksi', 5, 6, 'CURRENCY', '"Rp" #,##0');
    formatColumn('Transaksi', 7, 9, 'CURRENCY', '"Rp" #,##0');
    formatColumn('Transaksi', 18, 20, 'CURRENCY', '"Rp" #,##0');
    formatColumn('Transaksi', 11, 12, 'DATE_TIME', 'dd/mm/yyyy hh:mm:ss');
    formatColumn('Transaksi', 13, 14, 'DATE_TIME', 'dd/mm/yyyy hh:mm:ss');
    formatColumn(feeSheet, 0, 1, 'TEXT', '@');
    formatColumn(feeSheet, 6, 7, 'DATE_TIME', 'dd/mm/yyyy hh:mm:ss');
    formatColumn(feeSheet, 8, 9, 'DATE_TIME', 'dd/mm/yyyy hh:mm:ss');
    for (final (title, count) in [
      ('Nasabah', 8),
      ('Transaksi', 20),
      (feeSheet, 10)
    ]) {
      final sheetId = sheetIds[title];
      if (sheetId == null) continue;
      requests.addAll([
        {
          'updateSheetProperties': {
            'properties': {
              'sheetId': sheetId,
              'gridProperties': {'frozenRowCount': 1}
            },
            'fields': 'gridProperties.frozenRowCount',
          }
        },
        {
          'repeatCell': {
            'range': {
              'sheetId': sheetId,
              'startRowIndex': 0,
              'endRowIndex': 1,
              'startColumnIndex': 0,
              'endColumnIndex': count
            },
            'cell': {
              'userEnteredFormat': {
                'backgroundColor': {'red': 0.02, 'green': 0.47, 'blue': 0.34},
                'textFormat': {
                  'bold': true,
                  'foregroundColor': {'red': 1, 'green': 1, 'blue': 1}
                },
                'wrapStrategy': 'WRAP',
              }
            },
            'fields': 'userEnteredFormat',
          }
        },
        {
          'updateDimensionProperties': {
            'range': {
              'sheetId': sheetId,
              'dimension': 'COLUMNS',
              'startIndex': 0,
              'endIndex': count
            },
            'properties': {'pixelSize': 160},
            'fields': 'pixelSize',
          }
        },
      ]);
    }
    final transactionId = sheetIds['Transaksi'];
    if (transactionId != null) {
      requests.add({
        'updateDimensionProperties': {
          'range': {
            'sheetId': transactionId,
            'dimension': 'COLUMNS',
            'startIndex': 16,
            'endIndex': 17
          },
          'properties': {'pixelSize': 360},
          'fields': 'pixelSize',
        }
      });
      requests.add({
        'repeatCell': {
          'range': {
            'sheetId': transactionId,
            'startRowIndex': 1,
            'startColumnIndex': 16,
            'endColumnIndex': 17
          },
          'cell': {
            'userEnteredFormat': {'wrapStrategy': 'WRAP'}
          },
          'fields': 'userEnteredFormat.wrapStrategy',
        }
      });
    }
    if (requests.isNotEmpty) {
      await _decode(await _client.post(
          Uri.https(
              'sheets.googleapis.com', '/v4/spreadsheets/$id:batchUpdate'),
          headers: _headers,
          body: jsonEncode({'requests': requests})));
    }
  }

  Future<List<List<Object?>>> values(String spreadsheetId, String range) async {
    final uri = Uri.parse(
        'https://sheets.googleapis.com/v4/spreadsheets/$spreadsheetId/values/${Uri.encodeComponent(range)}?valueRenderOption=UNFORMATTED_VALUE');
    final body = await _decode(await _client.get(uri, headers: _headers));
    final result = (body['values'] as List<dynamic>? ?? const []);
    return result.map((row) => (row as List<dynamic>).cast<Object?>()).toList();
  }

  Future<int?> append(
      String spreadsheetId, String range, List<List<Object?>> rows) async {
    if (rows.isEmpty) return null;
    final uri = Uri.parse(
        'https://sheets.googleapis.com/v4/spreadsheets/$spreadsheetId/values/${Uri.encodeComponent(range)}:append?valueInputOption=RAW&insertDataOption=INSERT_ROWS');
    final body = await _decode(await _client.post(uri,
        headers: _headers,
        body: jsonEncode({'majorDimension': 'ROWS', 'values': rows})));
    final updatedRange = ((body['updates']
            as Map<String, dynamic>?)?['updatedRange'] as String?) ??
        '';
    final firstRow =
        RegExp(r'![A-Z]+(\d+):').firstMatch(updatedRange)?.group(1);
    if (firstRow == null) {
      throw Exception(
          'Google Sheets tidak mengembalikan nomor baris hasil sinkronisasi.');
    }
    return int.parse(firstRow);
  }

  Future<void> batchUpdateValues(
      String spreadsheetId, List<Map<String, Object?>> data,
      {String valueInputOption = 'RAW'}) async {
    if (data.isEmpty) return;
    await _decode(await _client.post(
      Uri.https('sheets.googleapis.com',
          '/v4/spreadsheets/$spreadsheetId/values:batchUpdate'),
      headers: _headers,
      body: jsonEncode({'valueInputOption': valueInputOption, 'data': data}),
    ));
  }

  Future<void> update(
      String spreadsheetId, String range, List<List<Object?>> rows,
      {String valueInputOption = 'RAW'}) async {
    if (rows.isEmpty) return;
    final uri = Uri.parse(
      'https://sheets.googleapis.com/v4/spreadsheets/$spreadsheetId/values/${Uri.encodeComponent(range)}',
    ).replace(queryParameters: {'valueInputOption': valueInputOption});
    await _decode(await _client.put(uri,
        headers: _headers,
        body: jsonEncode({'majorDimension': 'ROWS', 'values': rows})));
  }

  Future<String> saveExcelCopy(String name, Uint8List bytes) async {
    const mime =
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    final boundary = 'bank_sampah_${DateTime.now().microsecondsSinceEpoch}';
    final body = BytesBuilder()
      ..add(utf8.encode('--$boundary\r\n'
          'Content-Type: application/json; charset=UTF-8\r\n\r\n'
          '${jsonEncode({'name': name, 'mimeType': mime})}\r\n'
          '--$boundary\r\nContent-Type: $mime\r\n\r\n'))
      ..add(bytes)
      ..add(utf8.encode('\r\n--$boundary--\r\n'));
    final result = await _decode(await _client.post(
      Uri.https('www.googleapis.com', '/upload/drive/v3/files', {
        'uploadType': 'multipart',
        'fields': 'id,webViewLink',
      }),
      headers: {
        ..._headers,
        'Content-Type': 'multipart/related; boundary=$boundary',
      },
      body: body.takeBytes(),
    ));
    return result['webViewLink'] as String? ??
        'https://drive.google.com/file/d/${result['id']}/view';
  }

  void close() => _client.close();
}
