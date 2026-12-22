part of '../main.dart';

class EntryForm extends StatefulWidget {
  const EntryForm(
      {super.key,
      required this.store,
      required this.type,
      required this.changed,
      this.initial});
  final Store store;
  final String type;
  final VoidCallback changed;
  final Map<String, Object?>? initial;
  @override
  State<EntryForm> createState() => _EntryFormState();
}

class _EntryFormState extends State<EntryForm> {
  final name = TextEditingController();
  final amount = TextEditingController();
  final note = TextEditingController();
  final items = <WasteInput>[];
  List<Map<String, Object?>> people = [];
  Map<String, Object?>? selected;
  Fee fee = const Fee('PERSEN', 2);
  bool busy = false, loaded = false, loadFailed = false;
  bool get deposit => widget.type == 'SETOR';
  bool get editing => widget.initial != null;
  Fee get appliedFee {
    if (!editing) return fee;
    final percent = (widget.initial!['persen_admin'] as num).toDouble();
    if (percent > 0) return Fee('PERSEN', percent);
    return Fee('TUNAI', (widget.initial!['potongan_admin'] as num).toDouble());
  }

  @override
  void initState() {
    super.initState();
    final row = widget.initial;
    if (row != null) {
      name.text = row['nasabah_nama'] as String;
      note.text = (row['catatan'] as String?) ?? '';
      final saved = WasteItem.decode(row['rincian_sampah']);
      if (saved.isNotEmpty) {
        items.addAll(saved.map((i) =>
            WasteInput(category: i.category, weight: i.kg, price: i.price)));
      } else {
        final weight = (row['jumlah_kg'] as num).toDouble();
        final gross = (row['nominal_kotor'] as num).toDouble();
        items.add(WasteInput(
            category: 'Lainnya',
            weight: weight > 0 ? weight : null,
            price: weight > 0 ? gross / weight : null));
      }
    } else if (deposit) {
      items.add(WasteInput());
    }
    load();
  }

  Future<void> load() async {
    try {
      final customers = await widget.store.customers();
      final currentFee = await widget.store.fee();
      if (!mounted) return;
      setState(() {
        people = customers;
        fee = currentFee;
        loaded = true;
        loadFailed = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => loadFailed = true);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal memuat formulir: $e')));
    }
  }

  int get withdrawal => int.tryParse(amount.text) ?? 0;
  int get gross =>
      deposit ? WasteItem.total(items.map((i) => i.item).toList()) : withdrawal;
  bool get validItems => items.isNotEmpty && items.every((i) => i.valid);
  @override
  void dispose() {
    name.dispose();
    amount.dispose();
    note.dispose();
    for (final item in items) {
      item.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final matches = name.text.isEmpty || selected != null || editing
        ? <Map<String, Object?>>[]
        : people
            .where((p) => (p['nama'] as String)
                .toLowerCase()
                .contains(name.text.toLowerCase()))
            .take(4)
            .toList();
    final cut = deposit ? min(gross, appliedFee.cut(gross)) : 0;
    final balance = (selected?['saldo'] as num?)?.round() ?? 0;
    final canSave = loaded &&
        !busy &&
        name.text.trim().isNotEmpty &&
        gross > 0 &&
        (deposit ? validItems : selected != null && gross <= balance);
    return Scaffold(
        appBar: AppBar(
            title: Text(editing
                ? 'Edit Setoran'
                : deposit
                    ? 'Form Setor Sampah'
                    : 'Form Tarik Saldo')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          if (loadFailed)
            TextButton.icon(
                onPressed: load,
                icon: const Icon(Icons.refresh),
                label: const Text('Muat ulang formulir')),
          const FieldLabel('Nama Nasabah'),
          TextField(
              controller: name,
              onChanged: (v) => setState(() {
                    if (selected?['nama'] != v) selected = null;
                  }),
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.person_search),
                  hintText: 'Ketik nama nasabah...')),
          ...matches.map((p) => ListTile(
              dense: true,
              leading: const CircleAvatar(
                  backgroundColor: mint,
                  child: Icon(Icons.person, color: green)),
              title: Text(p['nama'] as String),
              subtitle: Text('Saldo: ${rupiah(p['saldo'] as num)}'),
              onTap: () => setState(() {
                    selected = p;
                    name.text = p['nama'] as String;
                  }))),
          if (!deposit && selected != null)
            Card(
                color: mint,
                child: ListTile(
                    title: const Text('Saldo Tersedia'),
                    subtitle: Text(rupiah(balance)),
                    trailing: TextButton(
                        onPressed: () =>
                            setState(() => amount.text = balance.toString()),
                        child: const Text('Tarik Semua')))),
          if (deposit) ...[
            const FieldLabel('Jenis Sampah'),
            ...items.asMap().entries.map((entry) {
              final index = entry.key;
              final item = entry.value;
              return Card(
                  key: ValueKey(item),
                  child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(children: [
                        Row(children: [
                          Expanded(
                              child: DropdownButton<String>(
                                  isExpanded: true,
                                  value: item.category,
                                  items: <String>{
                                    ...wasteCategories,
                                    item.category
                                  }
                                      .map((c) => DropdownMenuItem(
                                          value: c, child: Text(c)))
                                      .toList(),
                                  onChanged: (v) {
                                    if (v != null) {
                                      setState(() => item.category = v);
                                    }
                                  })),
                          if (items.length > 1)
                            IconButton(
                                tooltip: 'Hapus jenis',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => setState(() {
                                      items.removeAt(index);
                                      WidgetsBinding.instance
                                          .addPostFrameCallback(
                                              (_) => item.dispose());
                                    })),
                        ]),
                        TextField(
                            controller: item.kg,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (_) => setState(() {}),
                            decoration:
                                const InputDecoration(labelText: 'Berat (kg)')),
                        TextField(
                            controller: item.price,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                                labelText: 'Harga per kg (Rp)')),
                        Align(
                            alignment: Alignment.centerRight,
                            child: Text(rupiah(item.item.subtotal))),
                      ])));
            }),
            TextButton.icon(
                onPressed: () => setState(() => items.add(WasteInput())),
                icon: const Icon(Icons.add),
                label: const Text('Tambah jenis sampah')),
            Card(
                color: mint,
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(children: [
                      line('Total berat',
                          '${items.fold<double>(0, (sum, i) => sum + (i.weight.isFinite ? i.weight : 0))} kg'),
                      line('Total harga kotor', rupiah(gross)),
                      line('Potongan Admin (${appliedFee.label})',
                          '- ${rupiah(cut)}'),
                      line('Masuk saldo nasabah', rupiah(max(0, gross - cut)),
                          color: green, bold: true),
                    ]))),
          ] else ...[
            const FieldLabel('Nominal Penarikan (Rp)'),
            TextField(
                controller: amount,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(prefixText: 'Rp ')),
            if (gross > balance)
              Text('Nominal melebihi saldo ${rupiah(balance)}',
                  style: const TextStyle(color: red)),
          ],
          const FieldLabel('Catatan (Opsional)'),
          TextField(
              controller: note,
              minLines: 2,
              maxLines: 3,
              decoration:
                  const InputDecoration(hintText: 'Tulis catatan transaksi')),
          const SizedBox(height: 18),
          SizedBox(
              height: 54,
              child: FilledButton(
                  onPressed: canSave ? save : null,
                  child: busy
                      ? const CircularProgressIndicator()
                      : Text(editing
                          ? 'Simpan Perubahan'
                          : deposit
                              ? 'Simpan Setoran'
                              : 'Simpan Penarikan'))),
          if (!deposit)
            const Padding(
                padding: EdgeInsets.only(top: 12), child: PermanentNote()),
        ]));
  }

  Future<void> save() async {
    setState(() => busy = true);
    try {
      final values =
          deposit ? items.map((i) => i.item).toList() : <WasteItem>[];
      if (editing) {
        await widget.store.editDeposit(
            widget.initial!['id'] as String, name.text, values, note.text);
      } else {
        await widget.store.record(
            name: name.text,
            type: widget.type,
            amount: gross,
            kg: values.fold<double>(0, (sum, i) => sum + i.kg),
            items: values,
            note: note.text);
      }
      if (!mounted) return;
      widget.changed();
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }
}
