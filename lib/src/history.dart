part of '../main.dart';

class History extends StatefulWidget {
  const History({super.key, required this.store, required this.changed});
  final Store store;
  final VoidCallback changed;
  @override
  State<History> createState() => _HistoryState();
}

class _HistoryState extends State<History> {
  String type = 'SEMUA', status = 'AKTIF', period = 'Semua', query = '';
  bool inPeriod(Map<String, Object?> r) {
    final d = DateTime.tryParse(r['tanggal_waktu'] as String) ?? DateTime.now();
    final n = DateTime.now();
    if (period == 'Hari Ini') {
      return d.year == n.year && d.month == n.month && d.day == n.day;
    }
    if (period == 'Bulan Ini') return d.year == n.year && d.month == n.month;
    if (period == 'Minggu Ini') return n.difference(d).inDays < 7;
    return true;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Riwayat Transaksi')),
      body: FutureBuilder<List<Map<String, Object?>>>(
          future: widget.store.entries(type: type, status: status),
          builder: (context, snap) {
            final rows = (snap.data ?? [])
                .where(inPeriod)
                .where((r) =>
                    (r['nasabah_nama'] as String)
                        .toLowerCase()
                        .contains(query.toLowerCase()) ||
                    ((r['catatan'] as String?) ?? '')
                        .toLowerCase()
                        .contains(query.toLowerCase()))
                .toList();
            final kg = rows
                .where((r) => r['tipe'] == 'SETOR' && r['status'] == 'AKTIF')
                .fold<double>(
                    0, (a, r) => a + (r['jumlah_kg'] as num).toDouble());
            int sum(String type, String field) => rows
                .where((r) => r['tipe'] == type && r['status'] == 'AKTIF')
                .fold<int>(0, (a, r) => a + (r[field] as num).round());
            return ListView(padding: const EdgeInsets.all(16), children: [
              TextField(
                  decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Cari nama atau catatan'),
                  onChanged: (v) => setState(() => query = v)),
              chips(
                  ['SEMUA', 'SETOR', 'TARIK'],
                  type,
                  (v) => setState(() => type = v),
                  {'SEMUA': 'Semua', 'SETOR': 'Setor', 'TARIK': 'Tarik'}),
              chips(['Semua', 'Hari Ini', 'Minggu Ini', 'Bulan Ini'], period,
                  (v) => setState(() => period = v)),
              chips(
                  ['AKTIF', 'BATAL', 'SEMUA'],
                  status,
                  (v) => setState(() => status = v),
                  {
                    'AKTIF': 'Aktif',
                    'BATAL': 'Batal',
                    'SEMUA': 'Semua status'
                  }),
              Card(
                  color: mint,
                  child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(children: [
                        line('Total berat', '${kg.toStringAsFixed(1)} kg'),
                        line('Setor bersih',
                            rupiah(sum('SETOR', 'total_bersih'))),
                        line('Potongan admin',
                            rupiah(sum('SETOR', 'potongan_admin'))),
                        line('Total penarikan',
                            rupiah(sum('TARIK', 'total_bersih'))),
                      ]))),
              if (rows.isEmpty)
                const Empty(
                    icon: Icons.receipt_long,
                    title: 'Transaksi tidak ditemukan',
                    detail: 'Coba ubah pencarian atau filter.')
              else
                ...rows.map((r) => EntryCard(
                    row: r,
                    onTap: () =>
                        details(context, widget.store, r, widget.changed))),
            ]);
          }));
}

class Withdrawals extends StatefulWidget {
  const Withdrawals({super.key, required this.store});
  final Store store;
  @override
  State<Withdrawals> createState() => _WithdrawalsState();
}

class _WithdrawalsState extends State<Withdrawals> {
  String query = '', period = 'Semua';
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('History Penarikan'), actions: const [
        Padding(
            padding: EdgeInsets.only(right: 16),
            child: Center(
                child: Text('Permanen',
                    style:
                        TextStyle(color: teal, fontWeight: FontWeight.w700))))
      ]),
      body: FutureBuilder<List<Map<String, Object?>>>(
          future: widget.store.entries(type: 'TARIK'),
          builder: (context, snap) {
            final now = DateTime.now();
            final rows = (snap.data ?? []).where((r) {
              final d = DateTime.tryParse(r['tanggal_waktu'] as String) ?? now;
              final time = period == 'Hari Ini'
                  ? d.year == now.year &&
                      d.month == now.month &&
                      d.day == now.day
                  : period == 'Bulan Ini'
                      ? d.year == now.year && d.month == now.month
                      : period == 'Minggu Ini'
                          ? now.difference(d).inDays < 7
                          : true;
              return time &&
                  ((r['nasabah_nama'] as String)
                          .toLowerCase()
                          .contains(query.toLowerCase()) ||
                      ((r['catatan'] as String?) ?? '')
                          .toLowerCase()
                          .contains(query.toLowerCase()));
            }).toList();
            final total = rows.fold<int>(
                0, (a, r) => a + (r['total_bersih'] as num).round());
            return ListView(padding: const EdgeInsets.all(16), children: [
              const PermanentNote(),
              const SizedBox(height: 12),
              TextField(
                  decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Cari nama atau catatan'),
                  onChanged: (v) => setState(() => query = v)),
              chips(['Semua', 'Hari Ini', 'Minggu Ini', 'Bulan Ini'], period,
                  (v) => setState(() => period = v)),
              Card(
                  color: mint,
                  child: ListTile(
                      title: const Text('Total Penarikan Tercatat',
                          style: TextStyle(color: teal)),
                      subtitle: Text(rupiah(total),
                          style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: teal)),
                      trailing: Text('${rows.length} transaksi'))),
              if (rows.isEmpty)
                const Empty(
                    icon: Icons.lock_outline,
                    title: 'Belum ada penarikan',
                    detail: 'Catatan penarikan akan tersimpan di sini.')
              else
                ...rows.map((r) => EntryCard(
                    row: r,
                    permanent: true,
                    onTap: () => details(
                        context, widget.store, r, () => setState(() {})))),
            ]);
          }));
}
