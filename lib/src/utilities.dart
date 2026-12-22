part of '../main.dart';

EdgeInsets pagePadding(BuildContext context,
    {double top = 16, double bottom = 24}) {
  final width = MediaQuery.sizeOf(context).width;
  final horizontal = max(16.0, (width - 960) / 2);
  return EdgeInsets.fromLTRB(horizontal, top, horizontal, bottom);
}

String formatKilograms(num value) => value
    .toStringAsFixed(3)
    .replaceFirst(RegExp(r'\.?0+$'), '')
    .replaceAll('.', ',');

String rupiah(num n) {
  final digits = n.round().abs().toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write('.');
    out.write(digits[i]);
  }
  return 'Rp ${n < 0 ? '-' : ''}$out';
}

String newId() {
  final r = Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
