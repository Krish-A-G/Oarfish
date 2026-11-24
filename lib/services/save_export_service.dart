import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import '../data/models/game.dart';
import '../data/models/save_slot.dart';
import 'emulator_service.dart';
import 'save_manager_service.dart';

enum SaveExportStatus {
  success,
  cancelled,
  failure,
}

class SaveExportResult {
  final SaveExportStatus status;
  final String? exportedPath;
  final String? fileName;
  final int byteCount;
  final String? errorMessage;

  const SaveExportResult.success({
    required this.exportedPath,
    required this.fileName,
    required this.byteCount,
  })  : status = SaveExportStatus.success,
        errorMessage = null;

  const SaveExportResult.cancelled()
      : status = SaveExportStatus.cancelled,
        exportedPath = null,
        fileName = null,
        byteCount = 0,
        errorMessage = null;

  const SaveExportResult.failure(this.errorMessage)
      : status = SaveExportStatus.failure,
        exportedPath = null,
        fileName = null,
        byteCount = 0;

  bool get isSuccess => status == SaveExportStatus.success;
  bool get isCancelled => status == SaveExportStatus.cancelled;
  bool get isFailure => status == SaveExportStatus.failure;
}

typedef SaveFilePickerDelegate = Future<String?> Function({
  required String fileName,
  required Uint8List bytes,
  String? dialogTitle,
});

class SaveExportService {
  static final SaveExportService _instance = SaveExportService._internal();
  factory SaveExportService() => _instance;
  SaveExportService._internal();

  final EmulatorService _emulatorService = EmulatorService();
  final SaveManagerService _saveManagerService = SaveManagerService();

  /// Default file picker delegate using Android's Storage Access Framework via FilePicker
  static Future<String?> defaultFilePickerDelegate({
    required String fileName,
    required Uint8List bytes,
    String? dialogTitle,
  }) async {
    final uri = await FilePicker.saveFile(
      dialogTitle: dialogTitle ?? 'Export Battery Save (.sav)',
      fileName: fileName,
      bytes: bytes,
    );
    return uri?.toString();
  }

  /// Generates a standardized, sanitized export filename from game title and slot number.
  /// Example: "Pokémon Storm Silver", slot 1 -> "Pokemon_Storm_Silver_Slot_1.sav"
  static String generateExportFileName({
    required String gameTitle,
    required int slotNumber,
  }) {
    String clean = gameTitle
        .replaceAll('é', 'e')
        .replaceAll('É', 'E')
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');

    if (clean.isEmpty) {
      clean = 'Pokemon_Game';
    }

    return '${clean}_Slot_$slotNumber.sav';
  }

  /// Exports an occupied save slot's battery save (.sav) via Storage Access Framework (SAF).
  Future<SaveExportResult> exportSaveSlot({
    required Game game,
    required SaveSlot slot,
    SaveFilePickerDelegate? pickerDelegate,
  }) async {
    try {
      // 1. Verify slot is occupied
      if (!slot.isOccupied) {
        return const SaveExportResult.failure(
          'Cannot export an empty save slot. No save data exists.',
        );
      }

      // 2. Synchronize with running emulator thread if this exact slot is active
      if (_emulatorService.isSlotRunning(game.id, slot.slotNumber)) {
        final flushed = await _emulatorService.flushSaveForExport(
          gameId: game.id,
          slotNumber: slot.slotNumber,
        );
        if (!flushed) {
          return const SaveExportResult.failure(
            'Failed to flush pending in-memory save data from the active emulator core.',
          );
        }
      }

      // 3. Locate the battery save file on internal storage
      final saveFile = File(slot.batterySavePath);
      if (!await saveFile.exists()) {
        return SaveExportResult.failure(
          'Internal battery save file not found at: ${slot.batterySavePath}',
        );
      }

      final fileLength = await saveFile.length();
      if (fileLength == 0) {
        return const SaveExportResult.failure(
          'Internal save file is empty (0 bytes). Cannot export corrupted or incomplete save.',
        );
      }

      // 4. Validate format and size using SaveManagerService
      final validation = await _saveManagerService.validateSaveFile(saveFile, game.platform);
      if (!validation.isValid) {
        return SaveExportResult.failure(
          validation.errorMessage ?? 'Invalid battery save format.',
        );
      }

      // 5. Read raw battery bytes without modification
      final bytes = await saveFile.readAsBytes();
      if (bytes.length != fileLength || bytes.isEmpty) {
        return const SaveExportResult.failure(
          'Read byte count does not match filesystem size. Export aborted to prevent corruption.',
        );
      }

      // 6. Generate dynamic filename
      final fileName = generateExportFileName(
        gameTitle: game.title,
        slotNumber: slot.slotNumber,
      );

      // 7. Invoke Storage Access Framework (SAF) save file picker
      final delegate = pickerDelegate ?? defaultFilePickerDelegate;
      final exportedPath = await delegate(
        fileName: fileName,
        bytes: bytes,
        dialogTitle: 'Export Slot ${slot.slotNumber} Save (.sav)',
      );

      // 8. Handle user cancellation vs success
      if (exportedPath == null) {
        return const SaveExportResult.cancelled();
      }

      return SaveExportResult.success(
        exportedPath: exportedPath,
        fileName: fileName,
        byteCount: bytes.length,
      );
    } catch (e) {
      return SaveExportResult.failure('Failed to export save: $e');
    }
  }
}
