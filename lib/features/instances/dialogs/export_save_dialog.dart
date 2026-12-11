import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/game.dart';
import '../../../data/models/save_slot.dart';
import '../../../services/save_export_service.dart';

class ExportSaveDialog extends StatefulWidget {
  final Game game;
  final SaveSlot slot;

  const ExportSaveDialog({
    super.key,
    required this.game,
    required this.slot,
  });

  static Future<void> show(BuildContext context, {required Game game, required SaveSlot slot}) {
    return showDialog(
      context: context,
      builder: (ctx) => ExportSaveDialog(game: game, slot: slot),
    );
  }

  @override
  State<ExportSaveDialog> createState() => _ExportSaveDialogState();
}

class _ExportSaveDialogState extends State<ExportSaveDialog> {
  bool _isExporting = false;

  Future<void> _performExport() async {
    setState(() => _isExporting = true);
    try {
      final result = await SaveExportService().exportSaveSlot(
        game: widget.game,
        slot: widget.slot,
      );

      if (!mounted) return;

      if (result.isSuccess) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Save file exported successfully: ${result.fileName}'),
            backgroundColor: AppTheme.successGreen,
          ),
        );
        Navigator.of(context).pop();
      } else if (result.isCancelled) {
        // User cancelled picker dialog
      } else if (result.isFailure) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result.errorMessage ?? 'Failed to export save file.'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to export save: $e'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ext = widget.slot.batterySavePath.toLowerCase().endsWith('.dsv') ? 'dsv' : 'sav';
    final suggestedFileName = SaveExportService.generateExportFileName(
      gameTitle: widget.game.title,
      slotNumber: widget.slot.slotNumber,
      extension: ext,
    );

    return AlertDialog(
      backgroundColor: AppTheme.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        side: const BorderSide(color: AppTheme.cardBorder),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      actionsPadding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
      title: Row(
        children: [
          const Icon(Icons.file_upload_outlined, color: AppTheme.primaryOrange, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Export Instance ${widget.slot.slotNumber}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Game: ${widget.game.title}',
              style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.textPrimary, fontSize: 13),
            ),
            const SizedBox(height: 6),
            Text(
              'Source: ${widget.slot.saveFileDisplayName}',
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 11,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Export as: $suggestedFileName',
              style: const TextStyle(
                color: AppTheme.primaryOrange,
                fontSize: 12,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Export a copy of this instance battery save to another location.',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 12),
            Text(
              'Format: Battery Save (.$ext)',
              style: const TextStyle(color: AppTheme.primaryOrange, fontSize: 11, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppTheme.textSecondary,
            side: const BorderSide(color: AppTheme.cardBorder),
          ),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryOrange,
            foregroundColor: Colors.black,
          ),
          onPressed: _isExporting ? null : _performExport,
          child: _isExporting
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                )
              : Text('Export .$ext'),
        ),
      ],
    );
  }
}
