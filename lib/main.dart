import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:excel/excel.dart' as xlsx;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import 'google_sheets_sync.dart';
import 'google_sign_in_button.dart';

part 'src/utilities.dart';
part 'src/store.dart';
part 'src/app.dart';
part 'src/dashboard.dart';
part 'src/entry_form.dart';
part 'src/waste_items.dart';
part 'src/customers.dart';
part 'src/history.dart';
part 'src/settings.dart';
part 'src/shared_widgets.dart';
part 'src/excel_transfer.dart';

const googleServerClientId =
    '677573182370-e5qnm6g39jp6n6capslngihi0qcvm5hh.apps.googleusercontent.com';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) databaseFactory = databaseFactoryFfiWeb;
  final store = await Store.open();
  runApp(BankSampahApp(store: store));
}

const green = Color(0xFF047857);
const teal = Color(0xFF0F766E);
const mint = Color(0xFFE6F7F1);
const canvas = Color(0xFFF7FBF9);
const border = Color(0xFFD1EAE0);
const ink = Color(0xFF14241E);
const muted = Color(0xFF576D64);
const red = Color(0xFFB91C1C);
