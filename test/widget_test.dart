import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/main.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory testDir;

  setUp(() async {
    testDir = await Directory.systemTemp.createTemp('pokevault_ui_test_');
    SharedPreferences.setMockInitialValues({});
    final storage = AppStorageManager();
    await storage.initialize(customBaseDir: testDir);

    final db = AppDatabase();
    final testDb = await databaseFactoryFfi.openDatabase('${testDir.path}/ui_test.db');
    await db.initForTesting(testDb);
  });

  tearDown(() async {
    final db = AppDatabase();
    final database = await db.database;
    if (database.isOpen) {
      await database.close();
    }
    if (await testDir.exists()) {
      await testDir.delete(recursive: true);
    }
  });

  testWidgets('PokéVault initial UI smoke test: lands on Library', (WidgetTester tester) async {
    await tester.pumpWidget(const PokeVaultApp());

    // Allow sqflite_common_ffi isolate I/O to complete
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();

    // Verify Library screen is the default landing screen with ROM folder onboarding
    expect(find.text('Oarfish'), findsOneWidget);
    expect(find.text('Select ROM Folder'), findsOneWidget);
    expect(find.text('Select Folder'), findsOneWidget);
  });
}
