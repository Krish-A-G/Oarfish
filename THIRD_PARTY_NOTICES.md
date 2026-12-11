# Third-Party Notices and License Audit

This document records the third-party dependencies, prebuilt native binaries, and build components present in **Oarfish**, based strictly on repository inspection and installed package license files.

Where upstream provenance, license text, or source availability cannot be verified from repository artifacts, it is marked **UNVERIFIED**.

---

## 1. Prebuilt Native Binaries (`android/app/src/main/jniLibs/`)

The repository contains 8 prebuilt ELF shared libraries across `arm64-v8a` and `x86_64` (committed as opaque binaries in `f1252e2`). SHA-256 inspection confirms that the `lib*.so` and non-`lib` prefixed files in each ABI directory are **byte-for-byte identical duplicates**, representing 4 unique compiled binaries:

| ABI | Filename(s) | Size (Bytes) | SHA-256 | ELF Build ID | Observed Strings / Clues | Origin, Version & License Status |
| :--- | :--- | ---: | :--- | :--- | :--- | :--- |
| `arm64-v8a` | `libmgba_libretro_android.so`, `mgba_libretro_android.so` *(identical copy)* | 2,472,240 | `B5A6ED40EDE735EA7F1D56916F4CEED8C2AABE4D481FE3383AE2B5E5485B6545` | `e8b3e8ea932a89d99536fde20da9c859d99cbcf0` | `mgba_libretro.so`, `mGBA`, `0.11-212-7a12d6d` | **UNVERIFIED** — No embedded copyright/license text; no upstream source, commit SHA, or build recipe in repository (`docs/SAVE_FORMATS.md` mentions `mgba_0.10.3`, conflicting with `0.11-212-7a12d6d`). Upstream mGBA is typically MPL-2.0. |
| `x86_64` | `libmgba_libretro_android.so`, `mgba_libretro_android.so` *(identical copy)* | 2,493,952 | `946C8D859CCF1391C2BFBBC23AEF8B7A27870425B0B8E689FBB30DBD3D2927E1` | `8d8813b0423c1f64fc0294b62d0b533d182686d0` | `mgba_libretro.so`, `mGBA`, `0.11-212-7a12d6d` | **UNVERIFIED** — Same as above (`x86_64` build). |
| `arm64-v8a` | `libmelonds_libretro_android.so`, `melonds_libretro_android.so` *(identical copy)* | 2,086,736 | `4FE3B85A39EE804DD22C9602CB36CDDFB5752EAF4DB11E3DAE6391C68BDBCB3D` | `5621bf92194a2123d497c312d2d5249a10257e52` | `libretro.so`, `melonDS 0.9.3`, `/builds/libretro/melonDS/...`, `teakra` | **UNVERIFIED** — No embedded copyright/license text; no upstream source, commit SHA, or build recipe in repository (previous `README.md` claimed `0.9.5`, and `docs/MELONDS_INTEGRATION.md` claimed source/recipes are provided, which are absent). Upstream melonDS is typically GPL-3.0. |
| `x86_64` | `libmelonds_libretro_android.so`, `melonds_libretro_android.so` *(identical copy)* | 2,130,808 | `1319CF3811721CE37F6F2FB45AB43FF2D1289900E9825832C3A4A4F002B9063E` | `eac547a1bc3cf4949bbb65a8d0d703dd54a2ab68` | `libretro.so`, `melonDS 0.9.3`, `/builds/libretro/melonDS/...`, `teakra` | **UNVERIFIED** — Same as above (`x86_64` build). |

### Unresolved Binary Redistribution & Copyleft Obligations

If compiled `.so` binaries or Android APKs containing them are redistributed publicly, the repository **does not currently satisfy** the applicable open-source license obligations:

1. **Missing License Texts & Notices:** Neither full `GPL-3.0`, `MPL-2.0`, nor third-party component copyright notices (for example `libretro-common`, `teakra`, or compression/audio sublibraries embedded in the `.so` files) are bundled in the repository or app UI.
2. **Missing Complete Corresponding Source Code (GPL-3.0 / MPL-2.0):** Upstream `melonDS` (GPL-3.0) requires providing—or making a valid written offer/accompanying source archive for—the **exact corresponding source code, patches, and build scripts** used to compile the distributed `.so` binaries (`arm64-v8a` and `x86_64`). Upstream `mGBA` (MPL-2.0) likewise requires notifying recipients how to obtain source code for MPL-covered files and any modifications. None of those source trees, pinned commit hashes, or build recipes exist in this repository.
3. **Host Compatibility & Copyleft Scope:** Before distributing release APKs containing GPL-covered binaries linked/loaded at runtime, clarify and adopt a compatible application license and distribute complete corresponding source + license texts. (This repository currently has **no project `LICENSE` file**.)

---

## 2. Dart and Flutter Dependencies (`pubspec.yaml` & `pubspec.lock`)

All versions, copyright holders, license identifiers, and URLs below were verified directly against `pubspec.lock`, installed `LICENSE` / source headers in the local pub cache, and the Flutter SDK `LICENSE` file.

### Flutter SDK & Direct Dependencies

| Package | Locked Version | Scope | Copyright Holder *(from LICENSE/source)* | License | Authoritative Source |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `flutter` | `3.44.6` *(pubspec lock `0.0.0` SDK)* | Direct main | Copyright 2014 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/flutter |
| `sky_engine` | SDK (`0.0.0`) | Transitive (SDK) | Copyright 2014 The Flutter Authors *(Flutter engine SDK)* | `BSD-3-Clause` *(UNVERIFIED subcomponents outside Flutter `LICENSE`)* | https://github.com/flutter/flutter |
| `crypto` | `3.0.8` | Direct main | Copyright 2015, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/core/tree/main/pkgs/crypto |
| `cupertino_icons` | `1.0.9` | Direct main | Copyright (c) 2016 Vladimir Kharlampidi | `MIT` | https://github.com/flutter/packages/tree/main/third_party/packages/cupertino_icons |
| `file_picker` | `13.4.1` | Direct main | Copyright (c) 2018 Miguel Ruivo | `MIT` | https://github.com/vicajilau/flutter_file_picker/tree/main/packages/file_picker |
| `intl` | `0.19.0` | Direct main | Copyright 2013, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/i18n/tree/main/pkgs/intl |
| `path` | `1.9.1` | Direct main | Copyright 2014, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/core/tree/main/pkgs/path |
| `path_provider` | `2.1.6` | Direct main | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/path_provider/path_provider |
| `provider` | `6.1.5+1` | Direct main | Copyright (c) 2019 Remi Rousselet | `MIT` | https://github.com/rrousselGit/provider |
| `shared_preferences` | `2.5.6` | Direct main | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/shared_preferences/shared_preferences |
| `sqflite` | `2.4.6` | Direct main | Copyright (c) 2019, Alexandre Roux Tekartik | `BSD-2-Clause` | https://github.com/tekartik/sqflite/tree/master/sqflite |
| `sqflite_common_ffi` | `2.4.7` | Direct main | Copyright (c) 2019, Alexandre Roux Tekartik | `BSD-2-Clause` | https://github.com/tekartik/sqflite/tree/master/sqflite_common_ffi |
| `uuid` | `4.6.0` | Direct main | Copyright (c) 2021 Yulian Kuncheff | `MIT` | https://github.com/Daegalus/dart-uuid |
| `flutter_lints` | `6.0.0` | Direct dev | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/flutter_lints |
| `flutter_test` | SDK (`0.0.0`) | Direct dev | Copyright 2014 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/flutter |

### Transitive Dependencies (`pubspec.lock`)

| Package | Locked Version | Copyright Holder *(from LICENSE/source)* | License | Authoritative Source |
| :--- | :--- | :--- | :--- | :--- |
| `android_file_picker` | `2.2.1` | Copyright (c) 2018 Miguel Ruivo | `MIT` | https://github.com/vicajilau/flutter_file_picker/tree/main/packages/file_picker_android |
| `args` | `2.7.0` | Copyright 2013, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/core/tree/main/pkgs/args |
| `async` | `2.13.1` | Copyright 2015, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/core/tree/main/pkgs/async |
| `boolean_selector` | `2.1.2` | Copyright 2016, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/tools/tree/main/pkgs/boolean_selector |
| `characters` | `1.4.1` | Copyright 2019, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/core/tree/main/pkgs/characters |
| `clock` | `1.1.2` | Copyright 2013 Google Inc. *(source headers)* | `Apache-2.0` | https://github.com/dart-lang/tools/tree/main/pkgs/clock |
| `code_assets` | `1.2.1` | Copyright 2025, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/native/tree/main/pkgs/code_assets |
| `collection` | `1.19.1` | Copyright 2015, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/core/tree/main/pkgs/collection |
| `cross_file` | `0.3.5+5` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/cross_file |
| `dbus` | `0.8.1` | *(No copyright line in package `LICENSE`)* | `MPL-2.0` | https://github.com/canonical/dbus.dart |
| `fake_async` | `1.3.3` | Copyright 2014 Google Inc. *(source headers)* | `Apache-2.0` | https://github.com/dart-lang/test/tree/master/pkgs/fake_async |
| `ffi` | `2.2.0` | Copyright 2019, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/native/tree/main/pkgs/ffi |
| `ffi_leak_tracker` | `0.1.2` | Copyright (c) 2026, Halil Durmus | `BSD-3-Clause` | https://github.com/halildurmus/win32/tree/main/packages/ffi_leak_tracker |
| `file` | `7.0.1` | Copyright 2017, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/tools/tree/main/pkgs/file |
| `file_picker_darwin` | `2.5.2` | Copyright (c) 2018 Miguel Ruivo | `MIT` | https://github.com/vicajilau/flutter_file_picker/tree/main/packages/file_picker_darwin |
| `file_picker_linux` | `2.0.5` | Copyright (c) 2018 Miguel Ruivo | `MIT` | https://github.com/vicajilau/flutter_file_picker/tree/main/packages/file_picker_linux |
| `file_picker_platform_interface` | `4.3.0` | Copyright (c) 2018 Miguel Ruivo | `MIT` | https://github.com/vicajilau/flutter_file_picker/tree/main/packages/file_picker_platform_interface |
| `file_picker_web` | `4.2.2` | Copyright (c) 2018 Miguel Ruivo | `MIT` | https://github.com/vicajilau/flutter_file_picker/tree/main/packages/file_picker_web |
| `fixnum` | `1.1.1` | Copyright 2014, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/core/tree/main/pkgs/fixnum |
| `flutter_web_plugins` | SDK (`0.0.0`) | Copyright 2014 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/flutter |
| `glob` | `2.2.0` | Copyright 2014, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/tools/tree/main/pkgs/glob |
| `hooks` | `2.0.2` | Copyright 2025, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/native/tree/main/pkgs/hooks |
| `jni` | `1.2.1` | Copyright 2022, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/native/tree/main/pkgs/jni |
| `jni_flutter` | `1.1.0` | Copyright 2026, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/native/tree/main/pkgs/jni_flutter |
| `jni_util` | `1.0.0` | Copyright 2026, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/native/tree/main/pkgs/jni_util |
| `leak_tracker` | `11.0.2` | Copyright 2022, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/leak_tracker/tree/main/pkgs/leak_tracker |
| `leak_tracker_flutter_testing` | `3.0.10` | Copyright 2022, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/leak_tracker/tree/main/pkgs/leak_tracker_flutter_testing |
| `leak_tracker_testing` | `3.0.2` | Copyright 2022, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/leak_tracker/tree/main/pkgs/leak_tracker_testing |
| `lints` | `6.1.0` | Copyright 2021, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/core/tree/main/pkgs/lints |
| `logging` | `1.3.0` | Copyright 2013, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/core/tree/main/pkgs/logging |
| `matcher` | `0.12.19` | Copyright 2014, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/test/tree/master/pkgs/matcher |
| `material_color_utilities` | `0.13.0` | Copyright 2021 Google LLC *(source headers)* | `Apache-2.0` | https://github.com/material-foundation/material-color-utilities/tree/main/dart |
| `meta` | `1.18.0` | Copyright 2016, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/sdk/tree/main/pkg/meta |
| `native_toolchain_c` | `0.19.2` | Copyright 2023, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/native/tree/main/pkgs/native_toolchain_c |
| `nested` | `1.0.0` | Copyright (c) 2019 Remi Rousselet | `MIT` | https://github.com/rrousselGit/nested |
| `objective_c` | `9.5.0` | Copyright 2024, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/native/tree/main/pkgs/objective_c |
| `package_config` | `3.0.0` | Copyright 2019, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/tools/tree/main/pkgs/package_config |
| `path_provider_android` | `2.3.1` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/path_provider/path_provider_android |
| `path_provider_foundation` | `2.6.0` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/path_provider/path_provider_foundation |
| `path_provider_linux` | `2.2.2` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/path_provider/path_provider_linux |
| `path_provider_platform_interface` | `2.1.3` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/path_provider/path_provider_platform_interface |
| `path_provider_windows` | `2.3.0` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/path_provider/path_provider_windows |
| `petitparser` | `7.0.2` | Copyright (c) 2006-2024 Lukas Renggli | `MIT` | https://github.com/petitparser/dart-petitparser |
| `platform` | `3.2.0` | Copyright 2017, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/core/tree/main/pkgs/platform |
| `plugin_platform_interface` | `2.1.8` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/plugin_platform_interface |
| `pub_semver` | `2.2.1` | Copyright 2014, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/tools/tree/main/pkgs/pub_semver |
| `record_use` | `0.6.0` | Copyright 2024, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/native/tree/main/pkgs/record_use |
| `shared_preferences_android` | `2.5.5` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/shared_preferences/shared_preferences_android |
| `shared_preferences_foundation` | `2.5.7` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/shared_preferences/shared_preferences_foundation |
| `shared_preferences_linux` | `2.4.1` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/shared_preferences/shared_preferences_linux |
| `shared_preferences_platform_interface` | `2.4.2` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/shared_preferences/shared_preferences_platform_interface |
| `shared_preferences_web` | `2.4.3` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/shared_preferences/shared_preferences_web |
| `shared_preferences_windows` | `2.4.1` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/shared_preferences/shared_preferences_windows |
| `source_span` | `1.10.2` | Copyright 2014, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/tools/tree/main/pkgs/source_span |
| `sqflite_android` | `2.4.6` | Copyright (c) 2019, Alexandre Roux Tekartik | `BSD-2-Clause` | https://github.com/tekartik/sqflite/tree/master/sqflite_android |
| `sqflite_common` | `2.5.17` | Copyright (c) 2019, Alexandre Roux Tekartik | `BSD-2-Clause` | https://github.com/tekartik/sqflite/tree/master/sqflite_common |
| `sqflite_darwin` | `2.4.6` | Copyright (c) 2019, Alexandre Roux Tekartik | `BSD-2-Clause` | https://github.com/tekartik/sqflite/tree/master/sqflite_darwin |
| `sqflite_platform_interface` | `2.4.4` | Copyright (c) 2019, Alexandre Roux Tekartik | `BSD-2-Clause` | https://github.com/tekartik/sqflite/tree/master/sqflite_platform_interface |
| `sqlite3` | `3.5.2` | Copyright (c) 2020 Simon Binder *(pub package)* | `MIT` *(bundles native SQLite public-domain assets on applicable targets)* | https://github.com/simolus3/sqlite3.dart/tree/main/sqlite3 |
| `stack_trace` | `1.12.1` | Copyright 2014, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/tools/tree/main/pkgs/stack_trace |
| `stream_channel` | `2.1.4` | Copyright 2015, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/tools/tree/main/pkgs/stream_channel |
| `string_scanner` | `1.4.1` | Copyright 2014, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/tools/tree/main/pkgs/string_scanner |
| `synchronized` | `3.6.1+1` | Copyright (c) 2016, Alexandre Roux Tekartik | `MIT` | https://github.com/tekartik/synchronized.dart/tree/master/synchronized |
| `term_glyph` | `1.2.2` | Copyright 2017, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/tools/tree/main/pkgs/term_glyph |
| `test_api` | `0.7.11` | Copyright 2018, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/test/tree/master/pkgs/test_api |
| `typed_data` | `1.4.0` | Copyright 2015, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/core/tree/main/pkgs/typed_data |
| `vector_math` | `2.2.0` | Copyright 2015, Google Inc. | `BSD-3-Clause` | https://github.com/google/vector_math.dart |
| `vm_service` | `15.4.0` | Copyright 2015, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/sdk/tree/main/pkg/vm_service |
| `web` | `1.1.1` | Copyright 2023, the Dart project authors | `BSD-3-Clause` | https://github.com/dart-lang/web |
| `win32` | `6.4.0` | Copyright (c) 2024, Halil Durmus | `BSD-3-Clause` | https://github.com/halildurmus/win32 |
| `windows_file_picker` | `2.0.2` | Copyright (c) 2018 Miguel Ruivo | `MIT` | https://github.com/vicajilau/flutter_file_picker/tree/main/packages/file_picker_windows |
| `xdg_directories` | `1.1.0` | Copyright 2013 The Flutter Authors | `BSD-3-Clause` | https://github.com/flutter/packages/tree/main/packages/xdg_directories |
| `xml` | `7.0.1` | Copyright (c) 2006-2026 Lukas Renggli | `MIT` | https://github.com/renggli/dart-xml |
| `yaml` | `3.1.4` | Copyright (c) 2014, the Dart project authors; Copyright (c) 2006, Kirill Simonov | `MIT` | https://github.com/dart-lang/tools/tree/main/pkgs/yaml |

---

## 3. Native Android, Build & Bundled Assets

- **Kotlin Standard Library (`org.jetbrains.kotlin:kotlin-stdlib:2.3.20`):** Resolved in Android `releaseRuntimeClasspath`. *(Exact license text not bundled in repo; upstream Kotlin stdlib uses `Apache-2.0` — **UNVERIFIED** without full Gradle artifact notice collection).*
- **Flutter Android Engine (`io.flutter:armeabi_v7a_release`, `arm64_v8a_release`, `x86_64_release` `1.0.0-83675ed27633283e7fc296c8bca22e841224c096`):** Subject to the Flutter SDK `BSD-3-Clause` license and third-party engine notices.
- **Transitive AndroidX / JetBrains Gradle artifacts** pulled by `:android_file_picker`, `:shared_preferences_android`, `:sqflite_android`, `:jni`, and `:jni_flutter`: **UNVERIFIED** individually here; collect full POM/NOTICE metadata via Gradle before formal release publication.
- **Android NDK Platform Libraries (`liblog`, `libandroid`, `libjnigraphics`, `libdl`, `libOpenSLES`):** Linked from Android NDK `28.2.13676358` at build time (`CMakeLists.txt`).
- **Material Icons (`uses-material-design: true` in `pubspec.yaml`):** Bundled from Flutter SDK / Material Design (`Apache-2.0` **UNVERIFIED** notice location separately from Flutter SDK).
- **Custom Image Assets (`assets/images/oarfish_*.png`, `android/app/src/main/res/mipmap-*/`, `splash_logo.png`):** Repository branding assets; no explicit project license is currently declared.
