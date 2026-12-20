part of '../main.dart';

class EntryForm extends StatefulWidget {
  const EntryForm(
      {super.key,
      required this.store,
      required this.type,
      required this.changed});
  final Store store;
  final String type;
  final VoidCallback changed;
  @override
  State<EntryForm> createState() => _EntryFormState();
}

class _EntryFormState extends State<EntryForm> {
  final name = TextEditingController(),
      kg = TextEditingController(),
      amount = TextEditingController(),
      note = TextEditingController();
  List<Map<String, Object?>> people = [];
  Map<String, Object?>? selected;
  Fee fee = const Fee('PERSEN', 2);
  bool busy = false, loaded = false, loadFailed = false;
  @override
  void initState() {
    super.initState();
    load();
    name.addListener(nameChanged);
    amount.addListener(refresh);
    kg.addListener(refresh);
  }

  void refresh() {
    if (mounted) setState(() {});
  }

  void nameChanged() {
    if (selected != null && name.text != selected!['nama']) selected = null;
    refresh();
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
      if (mounted) {
        setState(() => loadFailed = true);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal memuat formulir: $e')));
      }
    }
  }

  int get amountValue =>
      int.tryParse(amount.text.replaceAll(RegExp('[^0-9]'), '')) ?? 0;
  @override
  void dispose() {
    name.dispose();
    kg.dispose();
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final deposit = widget.type == 'SETOR';
    final matches = name.text.isEmpty || selected != null
        ? <Map<String, Object?>>[]
        : people
            .where((p) => (p['nama'] as String)
                .toLowerCase()
                .contains(name.text.toLowerCase()))
            .take(4)
            .toList();
    final cut = deposit ? fee.cut(amountValue) : 0;
    final balance = (selected?['saldo'] as num?)?.round() ?? 0;
    return Scaffold(
        appBar: AppBar(
            title: Text(deposit ? 'Form Setor Sampah' : 'Form Tarik Saldo'),
            actions: deposit
                ? null
                : [
                    TextButton(
                        onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) =>
                                    Withdrawals(store: widget.store))),
                        child: const Text('History'))
                  ]),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          if (loadFailed)
            TextButton.icon(
                onPressed: load,
                icon: const Icon(Icons.refresh),
                label: const Text('Muat ulang formulir')),
          const FieldLabel('Nama Nasabah'),
          TextField(
              controller: name,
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
          if (deposit &&
              loaded &&
              selected == null &&
              name.text.isNotEmpty &&
              matches.isEmpty)
            ListTile(
                leading: const Icon(Icons.person_add, color: green),
                title: Text('+ Tambah nasabah baru: ${name.text}')),
          if (!deposit && selected != null)
            Card(
                color: mint,
                child: ListTile(
                    title: const Text('Saldo Tersedia',
                        style: TextStyle(color: teal)),
                    subtitle: Text(rupiah(balance),
                        style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            color: teal)),
                    trailing: TextButton(
                        onPressed: () => amount.text = balance.toString(),
                        child: const Text('Tarik Semua')))),
          if (deposit) ...[
            const FieldLabel('Jumlah Sampah (kg)'),
            TextField(
                controller: kg,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    hintText: 'Contoh: 2,5', suffixText: 'kg')),
            const FieldLabel('Harga (Rp)'),
            TextField(
                controller: amount,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    prefixText: 'Rp ', hintText: 'Nominal kotor')),
            Card(
                color: mint,
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(children: [
                      const Align(
                          alignment: Alignment.centerLeft,
                          child: Text('Rincian Otomatis',
                              style: TextStyle(
                                  fontWeight: FontWeight.w800, color: teal))),
                      const SizedBox(height: 12),
                      line('Harga Kotor', rupiah(amountValue)),
                      line('Potongan Admin (${fee.label})', '- ${rupiah(cut)}'),
                      const Divider(),
                      line('Masuk Saldo Nasabah (Bersih)',
                          rupiah(max(0, amountValue - cut)),
                          color: green, bold: true),
                    ]))),
          ] else ...[
            const FieldLabel('Nominal Penarikan (Rp)'),
            TextField(
                controller: amount,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    prefixText: 'Rp ', hintText: 'Nominal penarikan')),
            if (amountValue > balance)
              Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Nominal melebihi saldo ${rupiah(balance)}',
                      style: const TextStyle(color: red))),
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
                  style: FilledButton.styleFrom(
                      backgroundColor: deposit ? green : teal),
                  onPressed: !loaded ||
                          busy ||
                          amountValue < 1 ||
                          name.text.trim().isEmpty ||
                          (!deposit &&
                              (selected == null || amountValue > balance))
                      ? null
                      : save,
                  child: busy
                      ? const CircularProgressIndicator()
                      : Text(deposit ? 'Simpan Setoran' : 'Simpan Penarikan'))),
          if (!deposit)
            const Padding(
                padding: EdgeInsets.only(top: 12), child: PermanentNote()),
        ]));
  }

  Future<void> save() async {
    final isDeposit = widget.type == 'SETOR';
    final quantity = double.tryParse(kg.text.replaceAll(',', '.')) ?? 0;
    if (isDeposit && (!quantity.isFinite || quantity <= 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Isi jumlah sampah dengan benar.')));
      return;
    }
    setState(() => busy = true);
    try {
      await widget.store.record(
          name: name.text,
          type: widget.type,
          amount: amountValue,
          kg: quantity,
          note: note.text);
      widget.changed();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
    if (mounted) setState(() => busy = false);
  }
}
