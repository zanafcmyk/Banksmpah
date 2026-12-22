part of '../main.dart';

class Customers extends StatefulWidget {
  const Customers({super.key, required this.store, required this.changed});
  final Store store;
  final VoidCallback changed;
  @override
  State<Customers> createState() => _CustomersState();
}

class _CustomersState extends State<Customers> {
  String query = '';
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Nasabah')),
      body: FutureBuilder<List<Map<String, Object?>>>(
          future: widget.store.customers(),
          builder: (context, snap) {
            final list = (snap.data ?? [])
                .where((p) => (p['nama'] as String)
                    .toLowerCase()
                    .contains(query.toLowerCase()))
                .toList();
            final sum = list.fold<num>(0, (a, p) => a + (p['saldo'] as num));
            return ListView(padding: const EdgeInsets.all(16), children: [
              TextField(
                  decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Cari nama nasabah'),
                  onChanged: (v) => setState(() => query = v)),
              Card(
                  color: mint,
                  child: ListTile(
                      title: const Text('Total Saldo',
                          style: TextStyle(color: teal)),
                      subtitle: Text(rupiah(sum),
                          style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: teal)))),
              if (list.isEmpty)
                const Empty(
                    icon: Icons.groups_outlined,
                    title: 'Belum ada nasabah',
                    detail: 'Nasabah akan tercatat setelah setoran pertama.')
              else
                ...list.map((p) {
                  final initials = (p['nama'] as String)
                      .split(' ')
                      .take(2)
                      .map((s) => s.isEmpty ? '' : s[0])
                      .join()
                      .toUpperCase();
                  return Card(
                      child: ListTile(
                          leading: CircleAvatar(
                              backgroundColor: mint,
                              foregroundColor: green,
                              child: Text(initials)),
                          title: Text(p['nama'] as String,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text(
                              'Setor ${rupiah(p['setor'] as num)} • Tarik ${rupiah(p['tarik'] as num)}'),
                          trailing: Text(rupiah(p['saldo'] as num),
                              style: const TextStyle(
                                  color: green, fontWeight: FontWeight.w800)),
                          onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => CustomerDetail(
                                      store: widget.store,
                                      person: p,
                                      changed: widget.changed)))));
                }),
            ]);
          }));
}

class CustomerDetail extends StatelessWidget {
  const CustomerDetail(
      {super.key,
      required this.store,
      required this.person,
      required this.changed});
  final Store store;
  final Map<String, Object?> person;
  final VoidCallback changed;
  Future<void> rename(BuildContext context) async {
    final controller = TextEditingController(text: person['nama'] as String);
    final name = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
              title: const Text('Edit Nama Nasabah'),
              content: TextField(
                  controller: controller,
                  decoration: const InputDecoration(labelText: 'Nama nasabah')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog),
                    child: const Text('Batal')),
                FilledButton(
                    onPressed: () => Navigator.pop(dialog, controller.text),
                    child: const Text('Simpan')),
              ],
            ));
    controller.dispose();
    if (name == null || !context.mounted) return;
    try {
      await store.renameCustomer(person['id'] as String, name);
      changed();
      if (context.mounted) Navigator.pop(context);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: Text(person['nama'] as String), actions: [
        IconButton(
            tooltip: 'Edit nama nasabah',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => rename(context)),
      ]),
      body: FutureBuilder<List<Map<String, Object?>>>(
          future: store.entries(),
          builder: (context, snap) {
            final rows = (snap.data ?? [])
                .where((r) => r['nasabah_id'] == person['id'])
                .toList();
            return ListView(padding: const EdgeInsets.all(16), children: [
              Card(
                  color: mint,
                  child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Saldo Saat Ini',
                                style: TextStyle(color: teal)),
                            Text(rupiah(person['saldo'] as num),
                                style: const TextStyle(
                                    fontSize: 26,
                                    fontWeight: FontWeight.w800,
                                    color: teal)),
                            line('Total setor bersih',
                                rupiah(person['setor'] as num)),
                            line('Total tarik', rupiah(person['tarik'] as num)),
                          ]))),
              const FieldLabel('Riwayat Transaksi'),
              if (rows.isEmpty)
                const Empty(
                    icon: Icons.receipt_long,
                    title: 'Belum ada transaksi',
                    detail: 'Riwayat nasabah tampil di sini.')
              else
                ...rows.map((r) => EntryCard(
                    row: r, onTap: () => details(context, store, r, changed))),
            ]);
          }));
}
