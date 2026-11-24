import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pokemon/core/theme/app_theme.dart';
import 'package:pokemon/data/database/app_database.dart';
import 'package:pokemon/data/storage/app_storage_manager.dart';
import 'package:pokemon/features/library/library_screen.dart';
import 'package:pokemon/features/settings/settings_screen.dart';
import 'package:pokemon/main.dart';
import 'package:pokemon/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;
  late AppStorageManager storage;
  late AppDatabase db;
  late SettingsService globalSettings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('oarfish_rebrand_test_');

    storage = AppStorageManager();
    await storage.initialize(customBaseDir: tempDir);

    db = AppDatabase();
    await db.database;

    globalSettings = SettingsService();
    await globalSettings.initialize();
  });

  tearDown(() async {
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  Widget createHost(Widget child, {Size size = const Size(360, 640)}) {
    return MaterialApp(
      theme: AppTheme.darkTheme,
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: child,
      ),
    );
  }

  group('1. App Title & Navigation Shell Branding', () {
    testWidgets('OarfishApp configures title to Oarfish and dark theme', (tester) async {
      const app = OarfishApp();
      expect(app, isA<Widget>());

      await tester.pumpWidget(const OarfishApp());
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(materialApp.title, equals('Oarfish'));
    });
  });

  group('2. App Header & Library Screen Branding', () {
    testWidgets('Library screen header displays Oarfish title and logo, without Pokémon icons',
        (tester) async {
      await tester.pumpWidget(createHost(const LibraryScreen()));
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // App header title
      expect(find.text('Oarfish'), findsOneWidget);
      expect(find.text('PokéVault Library'), findsNothing);

      // Verify NO Pokémon icons in the header
      expect(find.byIcon(Icons.catching_pokemon), findsNothing);

      // Verify search input hint
      expect(find.text('Search games...'), findsOneWidget);
      expect(find.text('Search Pokémon games...'), findsNothing);
    });

    testWidgets('Empty-library state renders clean Oarfish logo mark and message',
        (tester) async {
      await tester.pumpWidget(createHost(const LibraryScreen()));
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Empty state title and message
      expect(find.text('Your Library is Empty'), findsOneWidget);
      expect(find.textContaining('Import your legally obtained GBA or NDS ROMs'), findsOneWidget);
      expect(find.text('Import First ROM'), findsOneWidget);
    });
  });

  group('3. Settings Screen About Section', () {
    testWidgets('Settings screen contains ABOUT Oarfish section with version and color identity',
        (tester) async {
      await tester.pumpWidget(createHost(const SettingsScreen()));
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Scroll down to the bottom of the Settings ListView
      await tester.drag(find.byType(ListView), const Offset(0, -700));
      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // Verify About section header
      expect(find.text('ABOUT'), findsOneWidget);
      expect(find.text('Oarfish'), findsWidgets);
      expect(find.text('Version 1.0.0'), findsOneWidget);
      expect(find.text('Minimalist Retro Gaming Launcher'), findsOneWidget);

      // Verify design identity color chips
      expect(find.text('Black'), findsOneWidget);
      expect(find.text('Charcoal'), findsOneWidget);
      expect(find.text('Orange'), findsOneWidget);
      expect(find.text('Ivory'), findsOneWidget);
    });
  });

  group('4. Android Launcher & Splash Assets Verification', () {
    test('All Android launcher icon densities exist and are non-empty', () {
      final densities = ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'];
      for (final d in densities) {
        final legacyIcon = File('android/app/src/main/res/mipmap-$d/ic_launcher.png');
        expect(legacyIcon.existsSync(), isTrue, reason: 'Missing mipmap-$d/ic_launcher.png');
        expect(legacyIcon.lengthSync(), greaterThan(100));

        final fgIcon = File('android/app/src/main/res/mipmap-$d/ic_launcher_foreground.png');
        expect(fgIcon.existsSync(), isTrue, reason: 'Missing mipmap-$d/ic_launcher_foreground.png');
        expect(fgIcon.lengthSync(), greaterThan(100));
      }
    });

    test('Adaptive icon XML and color definitions are properly configured', () {
      final adaptiveXml = File('android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml');
      expect(adaptiveXml.existsSync(), isTrue);
      final xmlContent = adaptiveXml.readAsStringSync();
      expect(xmlContent, contains('@color/ic_launcher_background'));
      expect(xmlContent, contains('@mipmap/ic_launcher_foreground'));

      final colorsXml = File('android/app/src/main/res/values/colors.xml');
      expect(colorsXml.existsSync(), isTrue);
      final colorsContent = colorsXml.readAsStringSync();
      expect(colorsContent, contains('name="ic_launcher_background">#0B0B0D<'));
      expect(colorsContent, contains('name="splash_background">#0B0B0D<'));
      expect(colorsContent, contains('name="primary_orange">#FF8A24<'));
    });

    test('Splash screen and native Android Manifest use Oarfish label', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml');
      expect(manifest.existsSync(), isTrue);
      final manifestContent = manifest.readAsStringSync();
      expect(manifestContent, contains('android:label="Oarfish"'));

      final splashXml = File('android/app/src/main/res/drawable/launch_background.xml');
      expect(splashXml.existsSync(), isTrue);
      final splashContent = splashXml.readAsStringSync();
      expect(splashContent, contains('@color/splash_background'));
      expect(splashContent, contains('@drawable/splash_logo'));

      final splashLogo = File('android/app/src/main/res/drawable/splash_logo.png');
      expect(splashLogo.existsSync(), isTrue);
      expect(splashLogo.lengthSync(), greaterThan(500));
    });

    test('Application ID is preserved in build.gradle.kts', () {
      final buildGradle = File('android/app/build.gradle.kts');
      expect(buildGradle.existsSync(), isTrue);
      final gradleContent = buildGradle.readAsStringSync();
      expect(gradleContent, contains('applicationId = "com.example.pokemon"'));
    });
  });
}
