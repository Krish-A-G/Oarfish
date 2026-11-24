import 'package:flutter/material.dart';
import '../core/theme/app_motion.dart';
import '../core/theme/app_theme.dart';
import '../services/rom_import_service.dart';
import 'app_loading_indicator.dart';

/// Modal dialog showing real-time, multi-stage ROM import progress.
class ImportProgressModal extends StatelessWidget {
  final RomImportStage stage;
  final String statusText;
  final String fileName;

  const ImportProgressModal({
    super.key,
    required this.stage,
    required this.statusText,
    required this.fileName,
  });

  static Future<T?> show<T>(
    BuildContext context, {
    required Stream<MapEntry<RomImportStage, String>> progressStream,
    required String fileName,
  }) {
    return showDialog<T>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StreamBuilder<MapEntry<RomImportStage, String>>(
        stream: progressStream,
        initialData: const MapEntry(
          RomImportStage.validatingFile,
          'Validating ROM file integrity...',
        ),
        builder: (context, snapshot) {
          final currentStage = snapshot.data?.key ?? RomImportStage.validatingFile;
          final currentText = snapshot.data?.value ?? 'Processing...';

          return ImportProgressModal(
            stage: currentStage,
            statusText: currentText,
            fileName: fileName,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isComplete = stage == RomImportStage.complete;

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
            // Header icon / loading indicator
            AnimatedSwitcher(
              duration: AppMotion.durationMedium,
              child: isComplete
                  ? Container(
                      key: const ValueKey('complete'),
                      width: 48,
                      height: 48,
                      decoration: const BoxDecoration(
                        color: Color(0x2E388E3C),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        color: AppTheme.successGreen,
                        size: 28,
                      ),
                    )
                  : const AppLoadingIndicator(
                      key: ValueKey('loading'),
                      size: LoadingSize.large,
                    ),
            ),
            const SizedBox(height: 18),

            // Dialog Title
            Text(
              isComplete ? 'ROM Imported Successfully!' : 'Importing ROM',
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),

            // Filename pill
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

            // Real Stage Checklist
            _buildStageRow(
              title: '1. Validate file format & integrity',
              isActive: stage == RomImportStage.validatingFile,
              isFinished: stage.index > RomImportStage.validatingFile.index,
            ),
            const SizedBox(height: 8),
            _buildStageRow(
              title: '2. Parse metadata & SHA-256 hash',
              isActive: stage == RomImportStage.parsingMetadata,
              isFinished: stage.index > RomImportStage.parsingMetadata.index,
            ),
            const SizedBox(height: 8),
            _buildStageRow(
              title: '3. Copy to isolated game storage',
              isActive: stage == RomImportStage.preparingStorage,
              isFinished: stage.index > RomImportStage.preparingStorage.index,
            ),
            const SizedBox(height: 8),
            _buildStageRow(
              title: '4. Initialize 4 independent save slots',
              isActive: stage == RomImportStage.seedingSlots,
              isFinished: stage.index >= RomImportStage.seedingSlots.index,
            ),
            const SizedBox(height: 14),

            // Active step text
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
        AnimatedSwitcher(
          duration: AppMotion.durationFast,
          child: Icon(
            iconData,
            key: ValueKey('$title-$isFinished-$isActive'),
            size: 15,
            color: iconColor,
          ),
        ),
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
