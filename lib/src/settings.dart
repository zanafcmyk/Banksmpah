part of '../main.dart';

class Settings extends StatefulWidget {
  const Settings(
      {super.key,
      required this.store,
      required this.email,
      required this.sheets,
      required this.spreadsheetId,
      required this.spreadsheetUrl,
      required this.onSync,
      required this.changed,
      required this.onLogout});
  final Store store;
  final String email;
  final GoogleSheetsSync? sheets;
  final String? spreadsheetId, spreadsheetUrl;
  final Future<void> Function() onSync;
  final VoidCallback changed, onLogout;
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  String mode = 'PERSEN';
  Fee current = const Fee('PERSEN', 2);
  final value = TextEditingController(text: '2'),
      note = TextEditingController();
  bool busy = false, syncing = false, transferring = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final fee = await widget.store.fee();
    if (!mounted) return;
    setState(() {
      current = fee;
      mode = fee.mode;
      value.text = fee.value.toString();
    });
  }

  @override
  void dispose() {
    value.dispose();
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Pengaturan')),
      body: ListView(padding: pagePadding(context), children: [
        const Text('Potongan Admin',
            style: TextStyle(
                fontSize: 20, fontWeight: FontWeight.w800, color: ink)),
        Card(
            child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Aktif saat ini: ${current.label}',
                          style: const TextStyle(
                              color: teal, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 14),
                      SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(
                                value: 'PERSEN', label: Text('Persen (%)')),
                            ButtonSegment(
                                value: 'TUNAI', label: Text('Tunai (Rp)'))
                          ],
                          selected: {
                            mode
                          },
                          onSelectionChanged: (v) =>
                              setState(() => mode = v.first)),
                      const SizedBox(height: 12),
                      TextField(
                          controller: value,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                              labelText: mode == 'PERSEN'
                                  ? 'Persentase admin'
                                  : 'Potongan tetap',
                              suffixText: mode == 'PERSEN' ? '%' : 'Rp')),
                      const SizedBox(height: 10),
                      TextField(
                          controller: note,
                          decoration: const InputDecoration(
                              labelText: 'Catatan alasan (opsional)')),
                      const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text(
                              'Hanya berlaku untuk transaksi setoran baru.',
                              style: TextStyle(color: muted, fontSize: 12))),
                      const SizedBox(height: 12),
                      SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                              onPressed: busy ? null : save,
                              child: busy
                                  ? const CircularProgressIndicator()
                                  : const Text('Simpan Perubahan'))),
                    ]))),
        const FieldLabel('Riwayat Perubahan Potongan Admin (Permanen)'),
        FutureBuilder<List<Map<String, Object?>>>(
            future: widget.store.db
                .query('riwayat_admin', orderBy: 'diubah_pada DESC'),
            builder: (context, snap) => Column(
                children: (snap.data ?? [])
                    .map((r) => Card(
                        child: ListTile(
                            leading: const Icon(Icons.history, color: teal),
                            title: Text(
                                '${r['nilai_lama']}${r['mode_lama'] == 'PERSEN' ? '%' : ' Rp'} → ${r['nilai_baru']}${r['mode'] == 'PERSEN' ? '%' : ' Rp'}'),
                            subtitle: Text(
                                (r['catatan'] as String?) ?? 'Perubahan admin'),
                            trailing:
                                const Icon(Icons.lock_outline, color: muted))))
                    .toList())),
        const FieldLabel('Database Google Sheets'),
        Card(
            child: Column(children: [
          ListTile(
              leading: const Icon(Icons.account_circle_outlined, color: teal),
              title: const Text('Akun Google'),
              subtitle: Text(widget.email)),
          if (widget.spreadsheetUrl != null)
            ListTile(
                leading: const Icon(Icons.link, color: teal),
                title: const Text('Link Google Sheets'),
                subtitle: Text(widget.spreadsheetUrl!,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                    tooltip: 'Salin link',
                    icon: const Icon(Icons.copy),
                    onPressed: () async {
                      await Clipboard.setData(
                          ClipboardData(text: widget.spreadsheetUrl!));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('Link spreadsheet disalin.')));
                      }
                    })),
          ListTile(
              leading: const Icon(Icons.sync, color: teal),
              title: const Text('Sinkronisasi penuh'),
              subtitle: Text(widget.spreadsheetId == null
                  ? 'Ketuk untuk menghubungkan Google Sheets'
                  : 'Kirim antrean lokal dan ambil pembaruan dari perangkat lain'),
              trailing: IconButton(
                  onPressed: syncing ? null : syncNow,
                  icon: syncing
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync))),
          FutureBuilder<int>(
              future: widget.store.pendingCount(),
              builder: (context, snap) => ListTile(
                  leading: const Icon(Icons.cloud_off_outlined, color: teal),
                  title: const Text('Antrean lokal'),
                  subtitle: Text(
                      '${snap.data ?? 0} transaksi/perubahan menunggu sinkronisasi'))),
        ])),
        const FieldLabel('Impor dan Ekspor Excel'),
        Card(
            child: Column(children: [
          ListTile(
              leading: const Icon(Icons.file_download_outlined, color: green),
              title: const Text('Ekspor Excel Bersih'),
              subtitle: const Text(
                  'Unduh .xlsx tanpa kolom ID sinkronisasi, dengan tanggal terbaca.'),
              onTap: transferring ? null : exportExcel),
          const Divider(height: 1),
          ListTile(
              leading: const Icon(Icons.cloud_upload_outlined, color: teal),
              title: const Text('Simpan Excel Bersih ke Drive'),
              subtitle: const Text(
                  'Buat salinan .xlsx yang siap diunduh dari Google Drive.'),
              onTap: transferring || widget.sheets == null
                  ? null
                  : exportExcelToDrive),
          const Divider(height: 1),
          ListTile(
              leading: const Icon(Icons.file_upload_outlined, color: teal),
              title: const Text('Impor dari Excel'),
              subtitle: const Text(
                  'Pilih berkas .xlsx dan periksa isinya sebelum mengimpor.'),
              onTap: transferring ? null : importExcel),
          if (transferring) const LinearProgressIndicator(),
        ])),
        const SizedBox(height: 12),
        SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
                onPressed: widget.onLogout,
                icon: const Icon(Icons.logout),
                label: const Text('Keluar (Logout)'))),
      ]));

  Future<void> exportExcel() async {
    setState(() => transferring = true);
    try {
      final bytes = await ExcelTransfer.export(widget.store);
      if (!mounted) return;
      final date = DateTime.now().toIso8601String().substring(0, 10);
      final result = await FilePicker.saveFile(
        dialogTitle: 'Simpan Excel Bank Sampah',
        fileName: 'Bank-Sampah-Bersih-$date.xlsx',
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        bytes: bytes,
      );
      if (mounted && (kIsWeb || result != null)) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Ekspor Excel selesai.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ekspor gagal: $e')));
      }
    } finally {
      if (mounted) setState(() => transferring = false);
    }
  }

  Future<void> exportExcelToDrive() async {
    final sheets = widget.sheets;
    if (sheets == null) return;
    setState(() => transferring = true);
    try {
      final bytes = await ExcelTransfer.export(widget.store);
      final stamp = DateTime.now()
          .toIso8601String()
          .split('.')
          .first
          .replaceAll(':', '-');
      final link =
          await sheets.saveExcelCopy('Bank-Sampah-Bersih-$stamp.xlsx', bytes);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Excel bersih tersimpan di Drive'),
          content: SelectableText(link),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Tutup')),
            FilledButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: link));
                if (dialog.mounted) Navigator.pop(dialog);
              },
              child: const Text('Salin link'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Penyimpanan ke Drive gagal: $e')));
      }
    } finally {
      if (mounted) setState(() => transferring = false);
    }
  }

  Future<void> importExcel() async {
    setState(() => transferring = true);
    try {
      final picked = await FilePicker.pickFile(
          type: FileType.custom, allowedExtensions: ['xlsx']);
      if (picked == null || !mounted) return;
      final length = await picked.length();
      if (length != null && length > 20 * 1024 * 1024) {
        throw const FormatException('Berkas maksimal 20 MB.');
      }
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      if (bytes.length > 20 * 1024 * 1024) {
        throw const FormatException(
            'Berkas harus tersedia dan maksimal 20 MB.');
      }
      final plan = ExcelImportPlan.read(bytes);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Pratinjau impor'),
          content: SingleChildScrollView(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Nasabah terbaca · ${plan.customers.length}'),
              Text('Transaksi terbaca · ${plan.transactions.length}'),
              Text('Riwayat admin terbaca · ${plan.fees.length}'),
              const SizedBox(height: 12),
              const Text(
                  'Data dengan ID yang sudah ada akan dilewati. Data lama tidak ditimpa.'),
              if (plan.errors.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                    '${plan.errors.length} baris tidak valid dan akan dilewati.',
                    style: const TextStyle(color: red)),
                ...plan.errors.take(5).map((e) => Text(e)),
              ],
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('Batal')),
            FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('Impor')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final result = await widget.store.importExcel(plan);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Diimpor · ${result['nasabah']} nasabah, ${result['transaksi']} transaksi, ${result['admin']} riwayat admin.')));
      widget.changed();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Impor gagal: $e')));
      }
    } finally {
      if (mounted) setState(() => transferring = false);
    }
  }

  Future<void> save() async {
    final n = double.tryParse(value.text.replaceAll(',', '.'));
    if (n == null || !n.isFinite) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Masukkan nilai potongan yang valid.')));
      return;
    }
    setState(() => busy = true);
    try {
      await widget.store.setFee(mode, n, note.text);
      if (!mounted) return;
      await load();
      if (!mounted) return;
      widget.changed();
      note.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Potongan admin tersimpan.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> syncNow() async {
    setState(() => syncing = true);
    try {
      await widget.onSync();
      await load();
      widget.changed();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Data berhasil disinkronkan.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
    if (mounted) setState(() => syncing = false);
  }
}
