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
    final sum =
        items.fold<double>(0, (sum, item) => sum + item.kg * item.price);
    return sum.isFinite && sum <= 9007199254740991 ? sum.round() : 0;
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
  bool get valid =>
      weight.isFinite && unitPrice.isFinite && weight > 0 && unitPrice > 0;
  WasteItem get item => WasteItem(category, weight, unitPrice);
  void dispose() {
    kg.dispose();
    price.dispose();
  }
}
