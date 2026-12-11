import 'package:flutter/material.dart';
import '../core/theme/app_motion.dart';
import '../core/theme/app_theme.dart';
import '../services/rom_import_service.dart';

class ImportProgressUpdate {
  final RomImportStage stage;
  final String statusText;
  final double? progress;

  const ImportProgressUpdate({
    required this.stage,
    required this.statusText,
    this.progress,
  });
}

/// Modal dialog showing real-time ROM import progress using a circular loading indicator.
/// Determinate progress is displayed when byte counts are available; indeterminate otherwise.
class ImportProgressModal extends StatelessWidget {
  final RomImportStage stage;
  final String statusText;
  final String fileName;
  final double? progress;

  const ImportProgressModal({
    super.key,
    required this.stage,
    required this.statusText,
    required this.fileName,
    this.progress,
  });

  static Future<T?> show<T>(
    BuildContext context, {
    required Stream<ImportProgressUpdate> progressStream,
    required String fileName,
  }) {
    return showDialog<T>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StreamBuilder<ImportProgressUpdate>(
        stream: progressStream,
        initialData: const ImportProgressUpdate(
          stage: RomImportStage.validatingFile,
          statusText: 'Validating ROM file integrity...',
          progress: null,
        ),
        builder: (context, snapshot) {
          final update = snapshot.data ??
              const ImportProgressUpdate(
                stage: RomImportStage.validatingFile,
                statusText: 'Processing...',
              );

          return ImportProgressModal(
            stage: update.stage,
            statusText: update.statusText,
            fileName: fileName,
            progress: update.progress,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pct = progress != null ? (progress!.clamp(0.0, 1.0) * 100).round() : null;

    return PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: AppTheme.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
          side: const BorderSide(color: AppTheme.cardBorder),
        ),
        contentPadding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Circular loading indicator (no tick animation during processing)
            SizedBox(
              width: 52,
              height: 52,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(
                    value: progress?.clamp(0.0, 1.0),
                    strokeWidth: 3.5,
                    backgroundColor: AppTheme.surfaceVariant,
                    color: AppTheme.primaryOrange,
                  ),
                  if (pct != null)
                    Text(
                      '$pct%',
                      style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            const Text(
              'Importing ROM',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),

            Text(
              fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppTheme.primaryOrange,
                fontSize: 11,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 16),

            _buildStageRow(
              title: '1. Validate ROM integrity',
              isActive: stage == RomImportStage.validatingFile,
              isFinished: stage.index > RomImportStage.validatingFile.index,
            ),
            const SizedBox(height: 8),
            _buildStageRow(
              title: '2. Parse metadata & SHA-256',
              isActive: stage == RomImportStage.parsingMetadata,
              isFinished: stage.index > RomImportStage.parsingMetadata.index,
            ),
            const SizedBox(height: 8),
            _buildStageRow(
              title: '3. Copy to game storage',
              isActive: stage == RomImportStage.preparingStorage,
              isFinished: stage.index > RomImportStage.preparingStorage.index,
            ),
            const SizedBox(height: 8),
            _buildStageRow(
              title: '4. Register in library & artwork',
              isActive: stage == RomImportStage.seedingSlots || stage == RomImportStage.complete,
              isFinished: stage == RomImportStage.complete,
            ),
            const SizedBox(height: 14),

            AnimatedSwitcher(
              duration: AppMotion.durationFast,
              child: Text(
                statusText,
                key: ValueKey(statusText),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 11,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStageRow({
    required String title,
    required bool isActive,
    required bool isFinished,
  }) {
    Color iconColor;
    IconData iconData;

    if (isFinished) {
      iconColor = AppTheme.successGreen;
      iconData = Icons.check_circle_rounded;
    } else if (isActive) {
      iconColor = AppTheme.primaryOrange;
      iconData = Icons.radio_button_checked_rounded;
    } else {
      iconColor = AppTheme.textMuted.withValues(alpha: 0.4);
      iconData = Icons.radio_button_unchecked_rounded;
    }

    return Row(
      children: [
        Icon(iconData, size: 15, color: iconColor),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: isFinished
                  ? AppTheme.textPrimary
                  : (isActive ? AppTheme.primaryOrange : AppTheme.textMuted),
              fontSize: 11,
              fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
            ),
          ),
        ),
      ],
    );
  }
}
