part of '../main.dart';

class EntryCard extends StatelessWidget {
  const EntryCard(
      {super.key,
      required this.row,
      required this.onTap,
      this.permanent = false});
  final Map<String, Object?> row;
  final VoidCallback onTap;
  final bool permanent;
  @override
  Widget build(BuildContext context) {
    final deposit = row['tipe'] == 'SETOR';
    final canceled = row['status'] == 'BATAL';
    final date =
        DateTime.tryParse(row['tanggal_waktu'] as String) ?? DateTime.now();
    final kg = (row['jumlah_kg'] as num?)?.toDouble() ?? 0;
    final net = (row['total_bersih'] as num).round();
    final amount = Text((deposit ? '+ ' : '- ') + rupiah(net),
        style: TextStyle(
            color: deposit ? green : teal,
            fontWeight: FontWeight.w800,
            fontSize: 14));
    return Card(
        child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: LayoutBuilder(builder: (context, constraints) {
          final compact = constraints.maxWidth < 440;
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(
                backgroundColor: mint,
                child: Icon(deposit ? Icons.south_west : Icons.north_east,
                    color: deposit ? green : teal)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(row['nasabah_nama'] as String,
                      style: const TextStyle(
                          color: ink,
                          fontSize: 16,
                          fontWeight: FontWeight.w700)),
                  if (canceled) const Pill('BATAL', red),
                  const SizedBox(height: 4),
                  Text(
                    '${deposit ? 'Setor • ${formatKilograms(kg)} kg' : 'Tarik • Permanen'} • ${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}',
                    style: const TextStyle(color: muted, fontSize: 13),
                  ),
                  Text(
                    '${row['sync_status'] == 'SYNCED' ? 'Tersinkron' : 'Menunggu sinkronisasi'}${((row['catatan'] as String?)?.isNotEmpty ?? false) ? ' • ${row['catatan'] as String}' : ''}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                  if (compact) ...[const SizedBox(height: 6), amount],
                ],
              ),
            ),
            if (!compact) ...[const SizedBox(width: 12), amount],
          ]);
        }),
      ),
    ));
  }
}

Future<void> details(BuildContext context, Store store,
    Map<String, Object?> row, VoidCallback changed) async {
  final deposit = row['tipe'] == 'SETOR';
  await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SingleChildScrollView(
          child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Detail ${deposit ? 'Setoran' : 'Penarikan'}',
                        style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: ink)),
                    line('Nasabah', row['nasabah_nama'].toString()),
                    line('Nominal kotor', rupiah(row['nominal_kotor'] as num)),
                    if (deposit)
                      ...WasteItem.decode(row['rincian_sampah']).map((item) =>
                          line('${item.category} • ${item.kg} kg',
                              '${rupiah(item.price)}/kg')),
                    if (deposit)
                      line('Potongan admin',
                          '- ${rupiah(row['potongan_admin'] as num)}'),
                    line(deposit ? 'Masuk saldo bersih' : 'Nominal tarik',
                        rupiah(row['total_bersih'] as num),
                        color: teal, bold: true),
                    line('Saldo sebelum transaksi',
                        rupiah(row['saldo_sebelum'] as num)),
                    line('Saldo sesudah transaksi',
                        rupiah(row['saldo_sesudah'] as num)),
                    line('Status sync',
                        (row['sync_status'] ?? 'PENDING').toString()),
                    line('Perangkat penginput',
                        (row['source_device'] ?? 'Android').toString()),
                    if (deposit && row['status'] == 'AKTIF')
                      SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('Edit Setoran'),
                            onPressed: () async {
                              Navigator.pop(sheet);
                              await Navigator.of(context).push<bool>(
                                  MaterialPageRoute(
                                      builder: (_) => EntryForm(
                                          store: store,
                                          type: 'SETOR',
                                          changed: changed,
                                          initial: row)));
                            },
                          )),
                    if (deposit && row['status'] == 'AKTIF')
                      Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                      foregroundColor: red),
                                  icon: const Icon(Icons.cancel_outlined),
                                  label: const Text('Batalkan Transaksi'),
                                  onPressed: () async {
                                    final ok = await showDialog<bool>(
                                        context: sheet,
                                        builder: (c) => AlertDialog(
                                                title: const Text(
                                                    'Batalkan setoran?'),
                                                content: const Text(
                                                    'Transaksi diberi status BATAL dan tetap tercatat.'),
                                                actions: [
                                                  TextButton(
                                                      onPressed: () =>
                                                          Navigator.pop(
                                                              c, false),
                                                      child: const Text(
                                                          'Kembali')),
                                                  FilledButton(
                                                      onPressed: () =>
                                                          Navigator.pop(
                                                              c, true),
                                                      child: const Text(
                                                          'Batalkan'))
                                                ]));
                                    if (ok == true) {
                                      await store
                                          .cancelDeposit(row['id'] as String);
                                      if (sheet.mounted) Navigator.pop(sheet);
                                      changed();
                                    }
                                  }))),
                    if (!deposit)
                      const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: PermanentNote()),
                  ]))));
}

Widget chips(
        List<String> values, String selected, ValueChanged<String> onSelect,
        [Map<String, String>? labels]) =>
    Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Wrap(
            spacing: 7,
            children: values
                .map((v) => ChoiceChip(
                    label: Text(labels?[v] ?? v),
                    selected: selected == v,
                    onSelected: (_) => onSelect(v)))
                .toList()));

Widget line(String label, String value,
        {Color color = ink, bool bold = false}) =>
    Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(
              child: Text(label,
                  style: TextStyle(
                      color: bold ? color : muted,
                      fontWeight: bold ? FontWeight.w700 : FontWeight.w400))),
          const SizedBox(width: 8),
          Flexible(
              child: Text(value,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                      color: color,
                      fontWeight: bold ? FontWeight.w800 : FontWeight.w600))),
        ]));

class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Text(text,
          style: const TextStyle(fontWeight: FontWeight.w700, color: ink)));
}

class PermanentNote extends StatelessWidget {
  const PermanentNote({super.key});
  @override
  Widget build(BuildContext context) => Card(
      color: const Color(0xFFFFF8E1),
      child: const ListTile(
          leading: Icon(Icons.lock_outline, color: Color(0xFF92400E)),
          title: Text('Catatan penarikan bersifat permanen',
              style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle:
              Text('Log penarikan tidak dapat dihapus atau dibatalkan.')));
}

class Pill extends StatelessWidget {
  const Pill(this.text, this.color, {super.key});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
          color: color.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(40)),
      child: Text(text,
          style: TextStyle(
              color: color, fontSize: 10, fontWeight: FontWeight.w800)));
}

class Empty extends StatelessWidget {
  const Empty(
      {super.key,
      required this.icon,
      required this.title,
      required this.detail});
  final IconData icon;
  final String title, detail;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(children: [
        Icon(icon, size: 38, color: teal),
        const SizedBox(height: 10),
        Text(title,
            style: const TextStyle(fontWeight: FontWeight.w800, color: ink)),
        const SizedBox(height: 5),
        Text(detail,
            textAlign: TextAlign.center, style: const TextStyle(color: muted)),
      ]));
}
