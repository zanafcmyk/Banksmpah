import 'dart:convert';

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
  GoogleSheetsSync(this.accessToken, {http.Client? client}) : _client = client ?? http.Client();
  final String accessToken;
  final http.Client _client;

  static const databaseName = 'Database_Bank_Sampah';
  static const appProperty = 'banksampah_db';
  static const _driveMime = 'application/vnd.google-apps.spreadsheet';

  Map<String, String> get _headers => {
    'Authorization': 'Bearer $accessToken',
    'Content-Type': 'application/json',
  };

  String _cell(List<Object?> row, int index, [String fallback = '']) =>
      index < row.length ? (row[index]?.toString() ?? fallback) : fallback;

  Future<Map<String, dynamic>> _decode(http.Response response) async {
    final body = response.body.isEmpty ? <String, dynamic>{} :
      jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = (body['error'] as Map<String, dynamic>?)?['message'] ?? response.body;
      throw Exception('Google API ${response.statusCode}: $message');
    }
    return body;
  }

  Future<SpreadsheetInfo> ensureDatabase() async {
    final query = "appProperties has { key='app' and value='banksampah_db' } and trashed=false";
    final driveUri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': query,
      'pageSize': '10',
      'fields': 'files(id,name,webViewLink,mimeType)',
      'spaces': 'drive',
    });
    final found = await _decode(await _client.get(driveUri, headers: _headers));
    final files = (found['files'] as List<dynamic>? ?? []);
    for (final item in files) {
      if (item is Map<String, dynamic> && item['mimeType'] == _driveMime) {
        final id = item['id'] as String;
        await _ensureTabs(id);
        return SpreadsheetInfo(id: id,
          url: (item['webViewLink'] as String?) ?? 'https://docs.google.com/spreadsheets/d/$id');
      }
    }

    final created = await _decode(await _client.post(
      Uri.https('sheets.googleapis.com', '/v4/spreadsheets'),
      headers: _headers,
      body: jsonEncode({
        'properties': {'title': databaseName},
        'sheets': [
          {'properties': {'title': 'Nasabah'}},
          {'properties': {'title': 'Transaksi'}},
          {'properties': {'title': 'RiwayatAdminFee'}},
        ],
      }),
    ));
    final id = created['spreadsheetId'] as String;
    await _decode(await _client.patch(
      Uri.https('www.googleapis.com', '/drive/v3/files/$id', {'fields': 'id,appProperties'}),
      headers: _headers,
      body: jsonEncode({'appProperties': {'app': appProperty}}),
    ));
    await _writeInitialHeaders(id);
    return SpreadsheetInfo(id: id,
      url: (created['spreadsheetUrl'] as String?) ?? 'https://docs.google.com/spreadsheets/d/$id');
  }

  Future<void> _ensureTabs(String id) async {
    final uri = Uri.https('sheets.googleapis.com', '/v4/spreadsheets/$id', {
      'fields': 'spreadsheetId,sheets.properties.title',
    });
    final body = await _decode(await _client.get(uri, headers: _headers));
    final sheets = (body['sheets'] as List<dynamic>? ?? []);
    final names = sheets.map((s) => (s as Map<String, dynamic>)['properties']['title'] as String).toSet();
    final missing = ['Nasabah', 'Transaksi', 'RiwayatAdminFee'].where((name) => !names.contains(name)).toList();
    if (missing.isNotEmpty) {
      final requests = missing.map((title) => {'addSheet': {'properties': {'title': title}}}).toList();
      await _decode(await _client.post(Uri.https(
        'sheets.googleapis.com', '/v4/spreadsheets/$id:batchUpdate'),
        headers: _headers, body: jsonEncode({'requests': requests})));
    }
    final nasabah = await values(id, 'Nasabah!A1:A1');
    if (nasabah.isEmpty) {
      await _writeInitialHeaders(id);
    } else {
      final missingHeaders = <Map<String, Object?>>[];
      final transactionHeader = await values(id, 'Transaksi!A1:A1');
      if (transactionHeader.isEmpty) {
        missingHeaders.add({'range': 'Transaksi!A1:P1', 'values': [[
          'id','tipe','nasabah_id','nasabah_nama','jumlah_kg','nominal_kotor','persen_admin','potongan_admin',
          'total_bersih','status','catatan','tanggal_waktu','source_device','synced_at','_sync_id','_nasabah_sync_id',
        ]]});
      }
      final feeHeader = await values(id, 'RiwayatAdminFee!A1:A1');
      if (feeHeader.isEmpty) {
        missingHeaders.add({'range': 'RiwayatAdminFee!A1:J1', 'values': [[
          'id','mode_lama','nilai_lama','mode_baru','nilai_baru','catatan','diubah_pada','source_device','synced_at','_sync_id',
        ]]});
      }
      await batchUpdateValues(id, missingHeaders);
      await _migrateNumericIds(id);
      await _formatAndHideTechnicalColumns(id);
    }
  }

  Future<void> _writeInitialHeaders(String id) async {
    await _decode(await _client.post(
      Uri.https('sheets.googleapis.com', '/v4/spreadsheets/$id/values:batchUpdate'),
      headers: _headers,
      body: jsonEncode({
        'valueInputOption': 'USER_ENTERED',
        'data': [
          {'range': 'Nasabah!A1:H1', 'values': [['id','nama','created_at','updated_at','total_setor','total_tarik','saldo_saat_ini','_sync_id']]},
          {'range': 'Transaksi!A1:P1', 'values': [['id','tipe','nasabah_id','nasabah_nama','jumlah_kg','nominal_kotor','persen_admin','potongan_admin','total_bersih','status','catatan','tanggal_waktu','source_device','synced_at','_sync_id','_nasabah_sync_id']]},
          {'range': 'RiwayatAdminFee!A1:J1', 'values': [['id','mode_lama','nilai_lama','mode_baru','nilai_baru','catatan','diubah_pada','source_device','synced_at','_sync_id']]},
        ],
      }),
    ));
    await _formatAndHideTechnicalColumns(id);
  }

  Future<void> _migrateNumericIds(String id) async {
    final headers = await Future.wait([
      values(id, 'Nasabah!H1:H1'),
      values(id, 'Transaksi!O1:P1'),
      values(id, 'RiwayatAdminFee!J1:J1'),
    ]);
    if (_cell(headers[0].isEmpty ? <Object?>[] : headers[0].first, 0) == '_sync_id' &&
        _cell(headers[1].isEmpty ? <Object?>[] : headers[1].first, 0) == '_sync_id' &&
        _cell(headers[1].isEmpty ? <Object?>[] : headers[1].first, 1) == '_nasabah_sync_id' &&
        _cell(headers[2].isEmpty ? <Object?>[] : headers[2].first, 0) == '_sync_id') {
      return;
    }

    final updates = <Map<String, Object?>>[];
    final customerRows = await values(id, 'Nasabah!A1:H');
    final customersHaveSyncIds = customerRows.isNotEmpty && _cell(customerRows.first, 7) == '_sync_id';
    final customerIdBySyncId = <String, int>{};

    if (customersHaveSyncIds) {
      for (var i = 1; i < customerRows.length; i++) {
        final syncId = _cell(customerRows[i], 7);
        if (syncId.isEmpty) continue;
        var numberId = int.tryParse(_cell(customerRows[i], 0));
        if (numberId == null || numberId < 1) {
          numberId = i;
          updates.add({'range': 'Nasabah!A${i + 1}', 'values': [[numberId]]});
        }
        customerIdBySyncId[syncId] = numberId;
        if (_cell(customerRows[i], 4).isEmpty) {
          final rowNumber = i + 1;
          updates.add({'range': 'Nasabah!E$rowNumber:G$rowNumber', 'values': [[
            '=SUMIFS(Transaksi!I:I,Transaksi!C:C,A$rowNumber,Transaksi!B:B,"SETOR",Transaksi!J:J,"AKTIF")',
            '=SUMIFS(Transaksi!I:I,Transaksi!C:C,A$rowNumber,Transaksi!B:B,"TARIK",Transaksi!J:J,"AKTIF")',
            '=E$rowNumber-F$rowNumber',
          ]]});
        }
      }
    } else if (customerRows.isNotEmpty) {
      final syncIds = <List<Object?>>[['_sync_id']];
      final numberIds = <List<Object?>>[];
      for (var i = 1; i < customerRows.length; i++) {
        final oldId = _cell(customerRows[i], 0);
        syncIds.add([oldId]);
        final hasData = customerRows[i].any((cell) => cell != null && cell.toString().isNotEmpty);
        numberIds.add([hasData ? i : null]);
        if (oldId.isNotEmpty) customerIdBySyncId[oldId] = i;
      }
      updates.add({'range': 'Nasabah!H1:H${customerRows.length}', 'values': syncIds});
      if (numberIds.isNotEmpty) {
        updates.add({'range': 'Nasabah!A2:A${customerRows.length}', 'values': numberIds});
      }
    }

    final transactionRows = await values(id, 'Transaksi!A1:P');
    final transactionsHaveSyncIds = transactionRows.isNotEmpty &&
      _cell(transactionRows.first, 14) == '_sync_id' &&
      _cell(transactionRows.first, 15) == '_nasabah_sync_id';
    if (!transactionsHaveSyncIds && transactionRows.isNotEmpty) {
      final transactionSyncIds = <List<Object?>>[['_sync_id', '_nasabah_sync_id']];
      final transactionNumberIds = <List<Object?>>[];
      final customerNumberIds = <List<Object?>>[];
      for (var i = 1; i < transactionRows.length; i++) {
        final oldId = _cell(transactionRows[i], 0);
        final oldCustomerId = _cell(transactionRows[i], 2);
        final numberCustomerId = customerIdBySyncId[oldCustomerId];
        final hasData = transactionRows[i].any((cell) => cell != null && cell.toString().isNotEmpty);
        if (hasData && oldCustomerId.isNotEmpty && numberCustomerId == null) {
          throw Exception('ID transaksi belum dapat dimigrasikan: nasabah terkait tidak ditemukan.');
        }
        transactionSyncIds.add([oldId, oldCustomerId]);
        transactionNumberIds.add([hasData ? i : null]);
        customerNumberIds.add([numberCustomerId]);
      }
      updates.add({'range': 'Transaksi!O1:P${transactionRows.length}', 'values': transactionSyncIds});
      if (transactionNumberIds.isNotEmpty) {
        updates.add({'range': 'Transaksi!A2:A${transactionRows.length}', 'values': transactionNumberIds});
        updates.add({'range': 'Transaksi!C2:C${transactionRows.length}', 'values': customerNumberIds});
      }
    } else {
      for (var i = 1; i < transactionRows.length; i++) {
        final syncId = _cell(transactionRows[i], 14);
        final customerSyncId = _cell(transactionRows[i], 15);
        if (syncId.isNotEmpty && customerSyncId.isNotEmpty && !customerIdBySyncId.containsKey(customerSyncId)) {
          throw Exception('ID transaksi belum dapat dimigrasikan: nasabah terkait tidak ditemukan.');
        }
        final numberId = int.tryParse(_cell(transactionRows[i], 0));
        if (syncId.isNotEmpty && (numberId == null || numberId < 1)) {
          updates.add({'range': 'Transaksi!A${i + 1}', 'values': [[i]]});
        }
        final numberCustomerId = customerIdBySyncId[customerSyncId];
        final currentCustomerId = int.tryParse(_cell(transactionRows[i], 2));
        if (numberCustomerId != null && currentCustomerId != numberCustomerId) {
          updates.add({'range': 'Transaksi!C${i + 1}', 'values': [[numberCustomerId]]});
        }
      }
    }

    final feeRows = await values(id, 'RiwayatAdminFee!A1:J');
    final feesHaveSyncIds = feeRows.isNotEmpty && _cell(feeRows.first, 9) == '_sync_id';
    if (!feesHaveSyncIds && feeRows.isNotEmpty) {
      final feeSyncIds = <List<Object?>>[['_sync_id']];
      final feeNumberIds = <List<Object?>>[];
      for (var i = 1; i < feeRows.length; i++) {
        feeSyncIds.add([_cell(feeRows[i], 0)]);
        final hasData = feeRows[i].any((cell) => cell != null && cell.toString().isNotEmpty);
        feeNumberIds.add([hasData ? i : null]);
      }
      updates.add({'range': 'RiwayatAdminFee!J1:J${feeRows.length}', 'values': feeSyncIds});
      if (feeNumberIds.isNotEmpty) {
        updates.add({'range': 'RiwayatAdminFee!A2:A${feeRows.length}', 'values': feeNumberIds});
      }
    } else {
      for (var i = 1; i < feeRows.length; i++) {
        final syncId = _cell(feeRows[i], 9);
        final numberId = int.tryParse(_cell(feeRows[i], 0));
        if (syncId.isNotEmpty && (numberId == null || numberId < 1)) {
          updates.add({'range': 'RiwayatAdminFee!A${i + 1}', 'values': [[i]]});
        }
      }
    }

    if (updates.isNotEmpty) {
      await batchUpdateValues(id, updates, valueInputOption: 'USER_ENTERED');
    }
  }

  Future<void> _formatAndHideTechnicalColumns(String id) async {
    final body = await _decode(await _client.get(Uri.https(
      'sheets.googleapis.com', '/v4/spreadsheets/$id',
      {'fields': 'sheets.properties(sheetId,title)'},
    ), headers: _headers));
    final sheetIds = <String, int>{};
    for (final item in (body['sheets'] as List<dynamic>? ?? [])) {
      final properties = (item as Map<String, dynamic>)['properties'] as Map<String, dynamic>;
      sheetIds[properties['title'] as String] = (properties['sheetId'] as num).toInt();
    }
    final columns = <(String, int, int)>[
      ('Nasabah', 7, 8), ('Transaksi', 14, 16), ('RiwayatAdminFee', 9, 10),
    ];
    final requests = <Map<String, Object?>>[];
    for (final (title, start, end) in columns) {
      final sheetId = sheetIds[title];
      if (sheetId == null) continue;
      requests.add({'updateDimensionProperties': {
        'range': {'sheetId': sheetId, 'dimension': 'COLUMNS', 'startIndex': start, 'endIndex': end},
        'properties': {'hiddenByUser': true}, 'fields': 'hiddenByUser',
      }});
    }
    void formatColumn(String title, int start, int end, String type, String pattern) {
      final sheetId = sheetIds[title];
      if (sheetId == null) return;
      requests.add({'repeatCell': {
        'range': {'sheetId': sheetId, 'startRowIndex': 1,
          'startColumnIndex': start, 'endColumnIndex': end},
        'cell': {'userEnteredFormat': {'numberFormat': {'type': type, 'pattern': pattern}}},
        'fields': 'userEnteredFormat.numberFormat',
      }});
    }
    formatColumn('Nasabah', 0, 1, 'NUMBER', '0');
    formatColumn('Nasabah', 2, 4, 'DATE_TIME', 'yyyy-mm-dd hh:mm:ss');
    formatColumn('Transaksi', 0, 1, 'NUMBER', '0');
    formatColumn('Transaksi', 2, 3, 'NUMBER', '0');
    formatColumn('Transaksi', 11, 12, 'DATE_TIME', 'yyyy-mm-dd hh:mm:ss');
    formatColumn('Transaksi', 13, 14, 'DATE_TIME', 'yyyy-mm-dd hh:mm:ss');
    formatColumn('RiwayatAdminFee', 0, 1, 'NUMBER', '0');
    formatColumn('RiwayatAdminFee', 6, 7, 'DATE_TIME', 'yyyy-mm-dd hh:mm:ss');
    formatColumn('RiwayatAdminFee', 8, 9, 'DATE_TIME', 'yyyy-mm-dd hh:mm:ss');
    if (requests.isNotEmpty) {
      await _decode(await _client.post(Uri.https(
        'sheets.googleapis.com', '/v4/spreadsheets/$id:batchUpdate'),
        headers: _headers, body: jsonEncode({'requests': requests})));
    }
  }

  Future<List<List<Object?>>> values(String spreadsheetId, String range) async {
    final uri = Uri.parse('https://sheets.googleapis.com/v4/spreadsheets/$spreadsheetId/values/${Uri.encodeComponent(range)}?valueRenderOption=UNFORMATTED_VALUE');
    final body = await _decode(await _client.get(uri, headers: _headers));
    final result = (body['values'] as List<dynamic>? ?? const []);
    return result.map((row) => (row as List<dynamic>).cast<Object?>()).toList();
  }

  Future<int?> append(String spreadsheetId, String range, List<List<Object?>> rows) async {
    if (rows.isEmpty) return null;
    final uri = Uri.parse('https://sheets.googleapis.com/v4/spreadsheets/$spreadsheetId/values/${Uri.encodeComponent(range)}:append?valueInputOption=RAW&insertDataOption=INSERT_ROWS');
    final body = await _decode(await _client.post(uri, headers: _headers,
      body: jsonEncode({'majorDimension': 'ROWS', 'values': rows})));
    final updatedRange = ((body['updates'] as Map<String, dynamic>?)?['updatedRange'] as String?) ?? '';
    final firstRow = RegExp(r'![A-Z]+(\d+):').firstMatch(updatedRange)?.group(1);
    if (firstRow == null) throw Exception('Google Sheets tidak mengembalikan nomor baris hasil sinkronisasi.');
    return int.parse(firstRow);
  }

  Future<void> batchUpdateValues(String spreadsheetId, List<Map<String, Object?>> data,
      {String valueInputOption = 'RAW'}) async {
    if (data.isEmpty) return;
    await _decode(await _client.post(
      Uri.https('sheets.googleapis.com', '/v4/spreadsheets/$spreadsheetId/values:batchUpdate'),
      headers: _headers,
      body: jsonEncode({'valueInputOption': valueInputOption, 'data': data}),
    ));
  }

  Future<void> update(String spreadsheetId, String range, List<List<Object?>> rows,
      {String valueInputOption = 'RAW'}) async {
    if (rows.isEmpty) return;
    final uri = Uri.parse(
      'https://sheets.googleapis.com/v4/spreadsheets/$spreadsheetId/values/${Uri.encodeComponent(range)}',
    ).replace(queryParameters: {'valueInputOption': valueInputOption});
    await _decode(await _client.put(uri, headers: _headers,
      body: jsonEncode({'majorDimension': 'ROWS', 'values': rows})));
  }

  void close() => _client.close();
}
