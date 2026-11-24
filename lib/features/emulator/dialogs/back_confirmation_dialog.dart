import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../../../services/emulator_service.dart';
import '../../../widgets/app_loading_indicator.dart';

enum BackDialogAction {
  cancel,
  quitWithoutSaving,
  quitWithSaving,
}

class BackConfirmationDialog extends StatefulWidget {
  final VoidCallback onQuitConfirmed;

  const BackConfirmationDialog({
    super.key,
    required this.onQuitConfirmed,
  });

  static bool isShowing = false;

  static Future<void> show(
    BuildContext context, {
    required VoidCallback onQuitConfirmed,
  }) async {
    if (isShowing) return;
    isShowing = true;
    try {
      await showDialog(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.black.withValues(alpha: 0.7),
        builder: (_) => BackConfirmationDialog(onQuitConfirmed: onQuitConfirmed),
      );
    } finally {
      isShowing = false;
    }
  }

  @override
  State<BackConfirmationDialog> createState() => _BackConfirmationDialogState();
}

class _BackConfirmationDialogState extends State<BackConfirmationDialog> {
  final EmulatorService _emulatorService = EmulatorService();
  bool _isProcessing = false;
  String _processingMessage = '';

  @override
  void initState() {
    super.initState();
    // Pause gameplay while confirmation dialog is shown
    _emulatorService.pause();
  }

  Future<void> _handleQuitWithSaving() async {
    setState(() {
      _isProcessing = true;
      _processingMessage = 'Flushing battery save memory to disk...';
    });

    await _emulatorService.quitWithSaving();

    if (mounted) {
      Navigator.of(context).pop();
      widget.onQuitConfirmed();
    }
  }

  Future<void> _handleQuitWithoutSaving() async {
    setState(() {
      _isProcessing = true;
      _processingMessage = 'Reverting session to initial checkpoint...';
    });

    await _emulatorService.quitWithoutSaving();

    if (mounted) {
      Navigator.of(context).pop();
      widget.onQuitConfirmed();
    }
  }

  void _handleCancel() {
    Navigator.of(context).pop();
    if (_emulatorService.isRunning) {
      _emulatorService.resume();
    }
  }

  @override
  Widget build(BuildContext context) {
    final checkpointFailed = _emulatorService.checkpointFailed;

    return Dialog(
      backgroundColor: AppTheme.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        side: const BorderSide(color: AppTheme.cardBorder, width: 1.2),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: _isProcessing
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: AppLoadingIndicator(
                  size: LoadingSize.medium,
                  label: _processingMessage,
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryOrange.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.arrow_back_rounded,
                          color: AppTheme.primaryOrange,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Text(
                        'Exit Emulation?',
                        style: TextStyle(
                          color: AppTheme.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Choose how you want to exit your current gameplay session:',
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 18),

                  // 1. Quit with Saving (Recommended action)
                  ElevatedButton.icon(
                    onPressed: _handleQuitWithSaving,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryOrange,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                      ),
                    ),
                    icon: const Icon(Icons.save_rounded, size: 18),
                    label: const Text(
                      'Save & Exit Game',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // 2. Quit without Saving (Reverts to checkpoint)
                  OutlinedButton.icon(
                    onPressed: checkpointFailed ? null : _handleQuitWithoutSaving,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.errorRed,
                      side: BorderSide(
                        color: checkpointFailed
                            ? AppTheme.cardBorder
                            : AppTheme.errorRed.withValues(alpha: 0.6),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                      ),
                    ),
                    icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                    label: const Text(
                      'Discard Changes & Exit',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                  ),
                  if (checkpointFailed) ...[
                    const SizedBox(height: 4),
                    const Text(
                      'Discard disabled: Session checkpoint could not be verified on start. Save & Exit is required to protect your battery save.',
                      style: TextStyle(color: AppTheme.errorRed, fontSize: 10),
                    ),
                  ],
                  const SizedBox(height: 10),

                  // 3. Cancel (Resume gameplay)
                  TextButton(
                    onPressed: _handleCancel,
                    child: const Text(
                      'Cancel (Resume Playing)',
                      style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
