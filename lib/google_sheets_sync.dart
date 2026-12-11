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
    'Authorization': 'Bearer ' + accessToken,
    'Content-Type': 'application/json',
  };

  Future<Map<String, dynamic>> _decode(http.Response response) async {
    final body = response.body.isEmpty ? <String, dynamic>{} :
      jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = (body['error'] as Map<String, dynamic>?)?['message'] ?? response.body;
      throw Exception('Google API ' + response.statusCode.toString() + ': ' + message.toString());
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
          url: (item['webViewLink'] as String?) ?? 'https://docs.google.com/spreadsheets/d/' + id);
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
      Uri.https('www.googleapis.com', '/drive/v3/files/' + id, {'fields': 'id,appProperties'}),
      headers: _headers,
      body: jsonEncode({'appProperties': {'app': appProperty}}),
    ));
    await _writeInitialHeaders(id);
    return SpreadsheetInfo(id: id,
      url: (created['spreadsheetUrl'] as String?) ?? 'https://docs.google.com/spreadsheets/d/' + id);
  }

  Future<void> _ensureTabs(String id) async {
    final uri = Uri.https('sheets.googleapis.com', '/v4/spreadsheets/' + id, {
      'fields': 'spreadsheetId,sheets.properties.title',
    });
    final body = await _decode(await _client.get(uri, headers: _headers));
    final sheets = (body['sheets'] as List<dynamic>? ?? []);
    final names = sheets.map((s) => (s as Map<String, dynamic>)['properties']['title'] as String).toSet();
    final missing = ['Nasabah', 'Transaksi', 'RiwayatAdminFee'].where((name) => !names.contains(name)).toList();
    if (missing.isNotEmpty) {
      final requests = missing.map((title) => {'addSheet': {'properties': {'title': title}}}).toList();
      await _decode(await _client.post(Uri.https(
        'sheets.googleapis.com', '/v4/spreadsheets/' + id + ':batchUpdate'),
        headers: _headers, body: jsonEncode({'requests': requests})));
    }
    final nasabah = await values(id, 'Nasabah!A1:A1');
    if (nasabah.isEmpty) await _writeInitialHeaders(id);
  }

  Future<void> _writeInitialHeaders(String id) async {
    await _decode(await _client.post(
      Uri.https('sheets.googleapis.com', '/v4/spreadsheets/' + id + '/values:batchUpdate'),
      headers: _headers,
      body: jsonEncode({
        'valueInputOption': 'USER_ENTERED',
        'data': [
          {'range': 'Nasabah!A1:G1', 'values': [['id','nama','created_at','updated_at','total_setor','total_tarik','saldo_saat_ini']]},
          {'range': 'Transaksi!A1:N1', 'values': [['id','tipe','nasabah_id','nasabah_nama','jumlah_kg','nominal_kotor','persen_admin','potongan_admin','total_bersih','status','catatan','tanggal_waktu','source_device','synced_at']]},
          {'range': 'RiwayatAdminFee!A1:I1', 'values': [['id','mode_lama','nilai_lama','mode_baru','nilai_baru','catatan','diubah_pada','source_device','synced_at']]},
        ],
      }),
    ));
  }

  Future<List<List<Object?>>> values(String spreadsheetId, String range) async {
    final uri = Uri.parse('https://sheets.googleapis.com/v4/spreadsheets/' +
      spreadsheetId + '/values/' + Uri.encodeComponent(range) + '?valueRenderOption=UNFORMATTED_VALUE');
    final body = await _decode(await _client.get(uri, headers: _headers));
    final result = (body['values'] as List<dynamic>? ?? const []);
    return result.map((row) => (row as List<dynamic>).cast<Object?>()).toList();
  }

  Future<void> append(String spreadsheetId, String range, List<List<Object?>> rows) async {
    if (rows.isEmpty) return;
    final uri = Uri.parse('https://sheets.googleapis.com/v4/spreadsheets/' +
      spreadsheetId + '/values/' + Uri.encodeComponent(range) +
      ':append?valueInputOption=USER_ENTERED&insertDataOption=INSERT_ROWS');
    await _decode(await _client.post(uri, headers: _headers,
      body: jsonEncode({'majorDimension': 'ROWS', 'values': rows})));
  }

  Future<void> update(String spreadsheetId, String range, List<List<Object?>> rows) async {
    if (rows.isEmpty) return;
    final uri = Uri.parse('https://sheets.googleapis.com/v4/spreadsheets/' +
      spreadsheetId + '/values/' + Uri.encodeComponent(range) + '?valueInputOption=USER_ENTERED');
    await _decode(await _client.put(uri, headers: _headers,
      body: jsonEncode({'majorDimension': 'ROWS', 'values': rows})));
  }

  void close() => _client.close();
}
