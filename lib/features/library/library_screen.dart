import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../data/database/app_database.dart';
import '../../data/models/game.dart';
import '../../data/models/platform_type.dart';
import '../../services/rom_import_service.dart';
import '../../services/save_slot_service.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/game_card.dart';
import '../../widgets/import_progress_modal.dart';
import '../../widgets/pressable_scale.dart';
import 'game_details_screen.dart';

class LibraryScreen extends StatefulWidget {
  final Function(Game)? onSelectGame;

  const LibraryScreen({super.key, this.onSelectGame});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final AppDatabase _db = AppDatabase();
  final RomImportService _importService = RomImportService();
  final SaveSlotService _slotService = SaveSlotService();
  final TextEditingController _searchController = TextEditingController();

  List<Game> _libraryGames = [];
  Map<String, int> _activeSlotCounts = {};
  String _searchQuery = '';
  PlatformType? _filterPlatform;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadLibrary();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadLibrary() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final games = await _db.getLibraryGames();

    // Query active slot counts for each game
    final counts = <String, int>{};
    for (final g in games) {
      final slots = await _slotService.getSlotsForGame(g.id);
      counts[g.id] = slots.where((s) => s.isOccupied).length;
    }

    if (!mounted) return;
    setState(() {
      _libraryGames = games;
      _activeSlotCounts = counts;
      _isLoading = false;
    });
  }

  Future<void> _importRom() async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: 'Select Pokémon GBA or NDS ROM',
        type: FileType.custom,
        allowedExtensions: ['gba', 'nds'],
      );

      if (files.isNotEmpty && files.first.path != null && mounted) {
        final file = File(files.first.path!);
        final progressController = StreamController<MapEntry<RomImportStage, String>>.broadcast();

        // Launch modal showing actual stages
        ImportProgressModal.show(
          context,
          progressStream: progressController.stream,
          fileName: p.basename(file.path),
        );

        Game? importedGame;
        try {
          importedGame = await _importService.importRom(
            file,
            onProgress: (stage, text) {
              if (!progressController.isClosed) {
                progressController.add(MapEntry(stage, text));
              }
            },
          );
          // Brief pause on complete to display success checkmark
          await Future.delayed(const Duration(milliseconds: 250));
        } finally {
          await progressController.close();
          if (mounted && Navigator.of(context, rootNavigator: true).canPop()) {
            Navigator.of(context, rootNavigator: true).pop();
          }
        }

        if (mounted) {
          await _loadLibrary();
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Imported "${importedGame.title}" successfully!'),
              backgroundColor: AppTheme.successGreen,
            ),
          );

          // Smooth navigation to Game Details
          Navigator.of(context).push(
            AppMotion.createPageRoute(
              page: GameDetailsScreen(game: importedGame),
            ),
          ).then((_) {
            if (mounted) _loadLibrary();
          });
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to import ROM: $e'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  List<Game> get _filteredGames {
    return _libraryGames.where((g) {
      final matchesSearch = g.title.toLowerCase().contains(_searchQuery.toLowerCase());
      final matchesPlatform = _filterPlatform == null || g.platform == _filterPlatform;
      return matchesSearch && matchesPlatform;
    }).toList();
  }

  void _openGameDetails(Game game) {
    Navigator.of(context).push(
      AppMotion.createPageRoute(
        page: GameDetailsScreen(game: game),
      ),
    ).then((_) => _loadLibrary());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                border: Border.all(
                  color: AppTheme.primaryOrange.withValues(alpha: 0.35),
                  width: 0.8,
                ),
              ),
              child: Image.asset(
                'assets/images/oarfish_small.png',
                width: 20,
                height: 20,
                fit: BoxFit.contain,
              ),
            ),
            const SizedBox(width: 10),
            const Flexible(
              child: Text(
                'Oarfish',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppTheme.oarfishIvory,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                  fontSize: 18,
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: AppTheme.textSecondary),
            tooltip: 'Refresh Library',
            onPressed: _loadLibrary,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppTheme.primaryOrange,
        foregroundColor: Colors.black,
        elevation: 2,
        icon: const Icon(Icons.add, size: 20),
        label: const Text(
          'Import ROM',
          style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 0.3),
        ),
        onPressed: _importRom,
      ),
      body: Column(
        children: [
          // 1. Search Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: TextField(
              controller: _searchController,
              onChanged: (val) => setState(() => _searchQuery = val),
              style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Search games...',
                hintStyle: const TextStyle(color: AppTheme.textMuted, fontSize: 13),
                prefixIcon: const Icon(Icons.search, color: AppTheme.textMuted, size: 18),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close, size: 16, color: AppTheme.textMuted),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: AppTheme.surfaceElevated,
                contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                  borderSide: const BorderSide(color: AppTheme.cardBorder),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                  borderSide: const BorderSide(color: AppTheme.cardBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                  borderSide: const BorderSide(color: AppTheme.primaryOrange, width: 1.2),
                ),
              ),
            ),
          ),

          // 2. Platform Filter Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                _buildFilterChip(
                  label: 'All Platforms',
                  isSelected: _filterPlatform == null,
                  onSelected: () => setState(() => _filterPlatform = null),
                ),
                const SizedBox(width: 8),
                _buildFilterChip(
                  label: 'GBA Only',
                  isSelected: _filterPlatform == PlatformType.gba,
                  onSelected: () => setState(() => _filterPlatform = _filterPlatform == PlatformType.gba ? null : PlatformType.gba),
                ),
                const SizedBox(width: 8),
                _buildFilterChip(
                  label: 'NDS Only',
                  isSelected: _filterPlatform == PlatformType.nds,
                  onSelected: () => setState(() => _filterPlatform = _filterPlatform == PlatformType.nds ? null : PlatformType.nds),
                ),
              ],
            ),
          ),

          const SizedBox(height: 6),

          // 3. Games Grid with Responsive Aspect Ratio
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryOrange))
                : _filteredGames.isEmpty
                    ? EmptyState(
                        customIcon: Image.asset(
                          'assets/images/oarfish_small.png',
                          width: 32,
                          height: 32,
                          fit: BoxFit.contain,
                        ),
                        title: _libraryGames.isEmpty ? 'Your Library is Empty' : 'No Matching Games',
                        message: _libraryGames.isEmpty
                            ? 'Import your legally obtained GBA or NDS ROMs to start playing.'
                            : 'Try adjusting your search terms or platform filter.',
                        actionLabel: _libraryGames.isEmpty ? 'Import First ROM' : null,
                        onAction: _libraryGames.isEmpty ? _importRom : null,
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          // Calculate responsive columns: 2 columns for phones, 3+ for tablets
                          final width = constraints.maxWidth;
                          final crossAxisCount = width > 600 ? 3 : 2;
                          // 0.74 aspect ratio provides plenty of vertical height to eliminate RenderFlex overflow
                          const childAspectRatio = 0.74;

                          return GridView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: crossAxisCount,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                              childAspectRatio: childAspectRatio,
                            ),
                            itemCount: _filteredGames.length,
                            itemBuilder: (ctx, i) {
                              final game = _filteredGames[i];
                              final count = _activeSlotCounts[game.id] ?? 0;

                              return GameCard(
                                game: game,
                                occupiedSlotCount: count,
                                onTap: () => _openGameDetails(game),
                                onMoreOptions: () => _openGameDetails(game),
                              );
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip({
    required String label,
    required bool isSelected,
    required VoidCallback onSelected,
  }) {
    return PressableScale(
      onTap: onSelected,
      pressedScale: 0.95,
      child: AnimatedContainer(
        duration: AppMotion.durationFast,
        curve: AppMotion.curveStandard,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? AppTheme.primaryOrange.withValues(alpha: 0.15) : AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          border: Border.all(
            color: isSelected ? AppTheme.primaryOrange : AppTheme.cardBorder,
            width: 1.0,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? AppTheme.primaryOrange : AppTheme.textSecondary,
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}
