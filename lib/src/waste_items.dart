part of '../main.dart';

const wasteCategories = <String>[
  'Batok',
  'Botol',
  'Besi A Besar',
  'Besi B Paku Kecil',
  'Kaleng',
  'Seng',
  'Botol Kaca',
  'Buku HVS',
  'Kardus',
  'Duplek',
  'Atom Keras',
  'Atom Warna',
  'Atom Putih',
  'Aluminium',
  'Tembaga Kabel',
  'Tembaga Dandang',
  'Kuningan',
  'Lainnya',
];

class WasteItem {
  const WasteItem(this.category, this.kg, this.price);
  final String category;
  final double kg;
  final double price;

  bool get valid =>
      category.trim().isNotEmpty &&
      kg.isFinite &&
      price.isFinite &&
      kg > 0 &&
      price > 0 &&
      (kg * price).isFinite &&
      kg * price <= 9007199254740991;

  int get subtotal => valid ? (kg * price).round() : 0;

  Map<String, Object?> toJson() =>
      {'kategori': category, 'kg': kg, 'harga': price};

  static List<WasteItem> decode(Object? value) {
    if (value is! String || value.isEmpty) return [];
    try {
      final rows = jsonDecode(value) as List<dynamic>;
      return rows
          .map((row) => WasteItem(
                row['kategori'] as String,
                (row['kg'] as num).toDouble(),
                (row['harga'] as num).toDouble(),
              ))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static int total(List<WasteItem> items) {
    if (items.isEmpty || items.any((item) => !item.valid)) return 0;
    var sum = 0;
    for (final item in items) {
      if (item.subtotal > 9007199254740991 - sum) return 0;
      sum += item.subtotal;
    }
    return sum;
  }
}

class WasteInput {
  WasteInput({this.category = 'Batok', double? weight, double? price})
      : kg = TextEditingController(text: weight?.toString()),
        price = TextEditingController(text: price?.toString());

  String category;
  final TextEditingController kg;
  final TextEditingController price;

  double get weight => double.tryParse(kg.text.replaceAll(',', '.')) ?? 0;
  double get unitPrice => double.tryParse(price.text.replaceAll(',', '.')) ?? 0;
  bool get valid => item.valid;
  WasteItem get item => WasteItem(category, weight, unitPrice);
  void dispose() {
    kg.dispose();
    price.dispose();
  }
}
