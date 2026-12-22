part of '../main.dart';

Future<void> openForm(BuildContext context, Store store, String type,
    VoidCallback changed, Future<void> Function() onSync) async {
  final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
          builder: (_) =>
              EntryForm(store: store, type: type, changed: changed)));
  changed();
  if (saved == true) {
    try {
      await onSync();
    } catch (_) {/* Keep it queued for automatic retry. */}
  }
}

class Dashboard extends StatefulWidget {
  const Dashboard(
      {super.key,
      required this.store,
      required this.email,
      required this.sheets,
      required this.onSync});
  final Store store;
  final String email;
  final GoogleSheetsSync? sheets;
  final Future<void> Function() onSync;
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  bool syncing = false;
  Future<Map<String, Object?>> load() async => {
        'sum': await widget.store.totals(),
        'entries': await widget.store.entries(),
        'pending': await widget.store.pendingCount(),
      };
  Future<void> syncNow() async {
    setState(() => syncing = true);
    try {
      await widget.onSync();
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

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, Object?>>(
      future: load(),
      builder: (context, snap) {
        final total = (snap.data?['sum'] as Map<String, num>?) ?? {};
        final entries =
            (snap.data?['entries'] as List<Map<String, Object?>>?) ?? [];
        final pending = (snap.data?['pending'] as int?) ?? 0;
        return SafeArea(
            child: RefreshIndicator(
                onRefresh: () async => setState(() {}),
                child:
                    ListView(padding: pagePadding(context, top: 12), children: [
                  Row(children: [
                    Image.asset('assets/images/bank_sampah_logo.png',
                        width: 32, height: 32),
                    const SizedBox(width: 8),
                    const Expanded(
                        child: Text('Bank Sampah Digital',
                            style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: ink))),
                    IconButton(
                        onPressed: syncing ? null : syncNow,
                        icon: syncing
                            ? const SizedBox.square(
                                dimension: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.sync, color: teal),
                        tooltip: 'Sinkronkan sekarang')
                  ]),
                  Text(widget.email,
                      style: const TextStyle(color: muted, fontSize: 12)),
                  const SizedBox(height: 7),
                  Align(
                      alignment: Alignment.centerLeft,
                      child: Chip(
                          avatar: Icon(
                              widget.sheets == null
                                  ? Icons.cloud_off_outlined
                                  : Icons.cloud_done_outlined,
                              size: 17,
                              color: widget.sheets == null ? muted : green),
                          label: Text(widget.sheets == null
                              ? 'Mode lokal • $pending menunggu sync'
                              : 'Google Drive • $pending menunggu sync'),
                          backgroundColor:
                              widget.sheets == null ? Colors.white : mint,
                          side: const BorderSide(color: border))),
                  const SizedBox(height: 12),
                  Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                          gradient: const LinearGradient(
                              colors: [green, Color(0xFF06825F), teal]),
                          borderRadius: BorderRadius.circular(22)),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('TOTAL SELURUH SALDO NASABAH',
                                style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700)),
                            const SizedBox(height: 8),
                            Text(rupiah(total['saldo'] ?? 0),
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 30,
                                    fontWeight: FontWeight.w800)),
                            const SizedBox(height: 12),
                            Row(children: [
                              const Icon(Icons.scale_outlined,
                                  color: Colors.white, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Total sampah terkumpul • ${formatKilograms(total['total_kg'] ?? 0)} kg',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                            ]),
                            const SizedBox(height: 22),
                            LayoutBuilder(builder: (context, constraints) {
                              final columns =
                                  constraints.maxWidth < 420 ? 2 : 3;
                              final width =
                                  (constraints.maxWidth - 12 * (columns - 1)) /
                                      columns;
                              return Wrap(
                                  spacing: 12,
                                  runSpacing: 12,
                                  children: [
                                    metric(width, 'Setor bersih hari ini',
                                        rupiah(total['masuk'] ?? 0)),
                                    metric(width, 'Potongan admin',
                                        rupiah(total['admin'] ?? 0)),
                                    metric(width, 'Penarikan hari ini',
                                        rupiah(total['tarik'] ?? 0)),
                                  ]);
                            }),
                          ])),
                  const SizedBox(height: 12),
                  LayoutBuilder(builder: (context, constraints) {
                    final stacked = constraints.maxWidth < 380;
                    final width = stacked
                        ? constraints.maxWidth
                        : (constraints.maxWidth - 10) / 2;
                    return Wrap(spacing: 10, runSpacing: 10, children: [
                      SizedBox(
                          width: width,
                          height: 52,
                          child: FilledButton.icon(
                              onPressed: () => openForm(
                                  context,
                                  widget.store,
                                  'SETOR',
                                  () => setState(() {}),
                                  widget.onSync),
                              icon: const Icon(Icons.add),
                              label: const Text('Setor Sampah'))),
                      SizedBox(
                          width: width,
                          height: 52,
                          child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                  backgroundColor: mint, foregroundColor: teal),
                              onPressed: () => openForm(
                                  context,
                                  widget.store,
                                  'TARIK',
                                  () => setState(() {}),
                                  widget.onSync),
                              icon: const Icon(Icons.south_west),
                              label: const Text('Tarik Saldo'))),
                    ]);
                  }),
                  const Padding(
                      padding: EdgeInsets.fromLTRB(0, 20, 0, 8),
                      child: Text('Transaksi Terbaru',
                          style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: ink))),
                  if (entries.isEmpty)
                    const Empty(
                        icon: Icons.receipt_long_outlined,
                        title: 'Belum ada transaksi',
                        detail: 'Catatan setor dan tarik akan tampil di sini.')
                  else
                    ...entries.take(8).map((e) => EntryCard(
                        row: e,
                        onTap: () => details(
                            context, widget.store, e, () => setState(() {})))),
                ])));
      });
  Widget metric(double width, String label, String value) => SizedBox(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: const TextStyle(color: Colors.white70, fontSize: 12)),
        const SizedBox(height: 4),
        Text(value,
            style: const TextStyle(
                color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700))
      ]));
}
