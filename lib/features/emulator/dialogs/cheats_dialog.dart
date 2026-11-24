import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/database/app_database.dart';
import '../../../data/models/cheat_code.dart';
import '../../../data/models/save_backup.dart';
import '../../../services/emulator_service.dart';

class CheatsDialog extends StatefulWidget {
  final String gameHash;

  const CheatsDialog({super.key, required this.gameHash});

  static Future<void> show(BuildContext context, String gameHash) {
    return showDialog(
      context: context,
      builder: (ctx) => CheatsDialog(gameHash: gameHash),
    );
  }

  @override
  State<CheatsDialog> createState() => _CheatsDialogState();
}

class _CheatsDialogState extends State<CheatsDialog> {
  final AppDatabase _db = AppDatabase();
  List<CheatCode> _cheats = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadCheats();
  }

  Future<void> _loadCheats() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final cheats = await _db.getCheatsForGame(widget.gameHash);
    if (!mounted) return;
    setState(() {
      _cheats = cheats;
      _isLoading = false;
    });
  }

  Future<void> _toggleCheat(CheatCode cheat) async {
    final updated = cheat.copyWith(isEnabled: !cheat.isEnabled);
    // If enabling a cheat, checkpoint save first for protection
    if (updated.isEnabled) {
      await EmulatorService().checkpointBatterySave(BackupType.manual);
    }
    await _db.updateCheat(updated);
    await _loadCheats();
  }

  void _showAddCheatDialog() {
    final nameCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    CheatType selectedType = CheatType.actionReplay;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: AppTheme.surfaceElevated,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
              side: const BorderSide(color: AppTheme.cardBorder),
            ),
            title: const Text('Add Cheat Code', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                      decoration: const InputDecoration(
                        labelText: 'Cheat Description',
                        hintText: 'e.g. 99x Rare Candies, Max Money',
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<CheatType>(
                      initialValue: selectedType,
                      dropdownColor: AppTheme.surfaceElevated,
                      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                      decoration: const InputDecoration(
                        labelText: 'Format',
                      ),
                      items: CheatType.values.map((t) {
                        return DropdownMenuItem(value: t, child: Text(t.label));
                      }).toList(),
                      onChanged: (val) => setDialogState(() => selectedType = val!),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: codeCtrl,
                      maxLines: 4,
                      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 12, fontFamily: 'monospace'),
                      decoration: const InputDecoration(
                        labelText: 'Cheat Code (Hex)',
                        hintText: 'XXXXXXXX YYYYYYYY',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: () => Navigator.of(ctx).pop(),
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
                onPressed: () async {
                  if (nameCtrl.text.trim().isEmpty || codeCtrl.text.trim().isEmpty) return;
                  final newCheat = CheatCode(
                    id: const Uuid().v4(),
                    gameHash: widget.gameHash,
                    name: nameCtrl.text.trim(),
                    code: codeCtrl.text.trim(),
                    type: selectedType,
                    isEnabled: true,
                  );
                  await _db.insertCheat(newCheat);
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  await _loadCheats();
                },
                child: const Text('Add Cheat'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surfaceElevated,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        side: const BorderSide(color: AppTheme.cardBorder),
      ),
      titlePadding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      actionsPadding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      title: Row(
        children: [
          const Icon(Icons.flash_on, color: AppTheme.primaryOrange, size: 20),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Cheat Engine',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.add, color: AppTheme.primaryOrange),
            tooltip: 'Add Cheat',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            onPressed: _showAddCheatDialog,
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 420,
          maxHeight: MediaQuery.of(context).size.height * 0.55,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Warning Banner
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppTheme.errorRed.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                border: Border.all(color: AppTheme.errorRed.withValues(alpha: 0.3)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: AppTheme.errorRed, size: 16),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Warning: Cheat codes modify memory directly. An automatic safety backup is saved before toggling.',
                      style: TextStyle(color: AppTheme.errorRed, fontSize: 10, height: 1.3),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Flexible(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryOrange))
                  : _cheats.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.symmetric(vertical: 24),
                            child: Text(
                              'No cheats added yet.\nTap "+" to add Action Replay or GameShark codes.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppTheme.textMuted, fontSize: 12, height: 1.4),
                            ),
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: _cheats.length,
                          separatorBuilder: (ctx, i) => const Divider(),
                          itemBuilder: (ctx, i) {
                            final cheat = _cheats[i];
                            return SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                cheat.name,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                              ),
                              subtitle: Text(
                                '${cheat.type.label} • ${cheat.code.split('\n').first}...',
                                style: const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                              ),
                              value: cheat.isEnabled,
                              activeThumbColor: AppTheme.primaryOrange,
                              onChanged: (val) => _toggleCheat(cheat),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
      actions: [
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.surfaceVariant,
            foregroundColor: AppTheme.textPrimary,
          ),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
