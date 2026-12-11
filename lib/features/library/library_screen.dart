import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../data/database/app_database.dart';
import '../../data/models/game.dart';
import '../../data/models/platform_type.dart';
import '../../services/rom_artwork_service.dart';
import '../../services/rom_folder_service.dart';
import '../../services/saf_bridge.dart';
import '../../services/settings_service.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/game_card.dart';
import 'game_details_screen.dart';

class LibraryScreen extends StatefulWidget {
  final FolderPickerDelegate? folderPickerDelegate;

  const LibraryScreen({super.key, this.folderPickerDelegate});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final AppDatabase _db = AppDatabase();
  final RomFolderService _folderService = RomFolderService();
  final RomArtworkService _artworkService = RomArtworkService();
  final SettingsService _settingsService = SettingsService();
  final TextEditingController _searchController = TextEditingController();

  List<Game> _games = [];
  Map<String, int> _occupiedSlotCounts = {};
  String _searchQuery = '';
  PlatformType? _filterPlatform;
  bool _isLoading = true;
  bool _isScanning = false;
  int _scanScanned = 0;
  int _scanTotal = 0;
  String _scanCurrentFile = '';
  String? _accessError;

  @override
  void initState() {
    super.initState();
    _loadLibrary(allowInitialFolderSync: true);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadLibrary({bool allowInitialFolderSync = false}) async {
    await _settingsService.initialize();
    final games = await _db.getLibraryGames();
    final counts = await _loadOccupiedCounts(games);

    if (!mounted) return;
    setState(() {
      _games = games;
      _occupiedSlotCounts = counts;
      _isLoading = false;
    });

    // Ensure cached artwork exists for loaded games without loading full ROMs.
    unawaited(_backfillMissingArtwork(games));

    // Only auto-scan on startup when a ROM folder is configured AND the DB cache is empty
    // (e.g. immediately after reinstall or first folder selection).
    if (allowInitialFolderSync && _settingsService.hasRomFolder && games.isEmpty) {
      unawaited(_scanRomFolder());
    }
  }

  Future<Map<String, int>> _loadOccupiedCounts(List<Game> games) async {
    final Map<String, int> counts = {};
    for (final game in games) {
      final slots = await _db.getSaveSlotsForGame(game.id);
      counts[game.id] = slots.where((s) => s.isOccupied).length;
    }
    return counts;
  }

  Future<void> _backfillMissingArtwork(List<Game> games) async {
    bool updatedAny = false;
    for (final game in games) {
      final artPath = game.artworkPath;
      final missing =
          artPath == null || artPath.isEmpty || !await File(artPath).exists();
      if (!missing) continue;

      final generatedPath = await _artworkService.ensureArtworkForGame(
        game,
        readRange: game.isSafUri
            ? (offset, len) => SafBridge.readRange(game.romPath, offset, len)
            : null,
      );
      if (generatedPath != null) {
        await _db.updateGame(game.copyWith(artworkPath: generatedPath));
        updatedAny = true;
      }
    }
    if (updatedAny && mounted) {
      final refreshed = await _db.getLibraryGames();
      if (mounted) {
        setState(() => _games = refreshed);
      }
    }
  }

  Future<void> _selectRomFolder() async {
    try {
      final selectedUri = await SafBridge.pickRomFolder(
        overrideDelegate: widget.folderPickerDelegate,
      );
      if (selectedUri == null || selectedUri.isEmpty) return;

      await _settingsService.setRomFolderUri(selectedUri);
      await _scanRomFolder(showSummaryToast: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to select ROM folder: $e'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
    }
  }

  Future<void> _scanRomFolder({bool showSummaryToast = false}) async {
    if (_isScanning) return;
    await _settingsService.initialize();
    if (!_settingsService.hasRomFolder) {
      if (mounted) {
        setState(() => _accessError = null);
      }
      return;
    }

    setState(() {
      _isScanning = true;
      _scanScanned = 0;
      _scanTotal = 0;
      _scanCurrentFile = '';
    });

    try {
      final result = await _folderService.scanLibrary(
        onProgress: (scanned, total, fileName) {
          if (!mounted) return;
          setState(() {
            _scanScanned = scanned;
            _scanTotal = total;
            _scanCurrentFile = fileName;
          });
        },
      );

      final counts = await _loadOccupiedCounts(result.games);
      if (!mounted) return;

      setState(() {
        _games = result.games;
        _occupiedSlotCounts = counts;
        _accessError = result.isAccessible
            ? null
            : (result.errorMessage ?? 'Selected ROM folder is inaccessible.');
        _isScanning = false;
      });

      if (showSummaryToast && result.isAccessible && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Found ${result.games.length} ${result.games.length == 1 ? 'game' : 'games'}',
            ),
            backgroundColor: AppTheme.successGreen,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isScanning = false;
        _accessError = 'Failed to scan ROM folder: $e';
      });
    }
  }

  List<Game> get _filteredGames {
    return _games.where((g) {
      final matchesSearch = g.title.toLowerCase().contains(
            _searchQuery.toLowerCase(),
          );
      final matchesPlatform =
          _filterPlatform == null || g.platform == _filterPlatform;
      return matchesSearch && matchesPlatform;
    }).toList();
  }

  void _openGameDetails(Game game) {
    Navigator.of(context)
        .push(AppMotion.createPageRoute(page: GameDetailsScreen(game: game)))
        .then((_) => _loadLibrary(allowInitialFolderSync: false));
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredGames;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppTheme.background,
        elevation: 0,
        titleSpacing: AppTheme.space16,
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.asset(
                'assets/images/oarfish_small.png',
                width: 26,
                height: 26,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Icon(
                  Icons.sports_esports_rounded,
                  size: 22,
                  color: AppTheme.primaryOrange,
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'Oarfish',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        actions: [
          if (_settingsService.hasRomFolder)
            IconButton(
              icon: _isScanning
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTheme.primaryOrange,
                      ),
                    )
                  : const Icon(Icons.refresh_rounded, color: AppTheme.primaryOrange),
              tooltip: 'Refresh Library',
              onPressed: _isScanning
                  ? null
                  : () => _scanRomFolder(showSummaryToast: true),
            ),
          IconButton(
            icon: const Icon(Icons.folder_open_rounded, color: AppTheme.textSecondary),
            tooltip: _settingsService.hasRomFolder
                ? 'Change ROM Folder'
                : 'Select ROM Folder',
            onPressed: _selectRomFolder,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          if (_isScanning)
            Container(
              width: double.infinity,
              color: AppTheme.surface,
              padding: const EdgeInsets.fromLTRB(
                AppTheme.space16,
                AppTheme.space8,
                AppTheme.space16,
                AppTheme.space8,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(
                    value: _scanTotal > 0 ? (_scanScanned / _scanTotal) : null,
                    backgroundColor: AppTheme.surfaceVariant,
                    color: AppTheme.primaryOrange,
                    minHeight: 3,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _scanTotal > 0
                        ? 'Scanning $_scanScanned / $_scanTotal — $_scanCurrentFile'
                        : 'Scanning ROM folder...',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),

          if (_accessError != null && _games.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(
                AppTheme.space16,
                AppTheme.space8,
                AppTheme.space16,
                0,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                border: Border.all(
                  color: AppTheme.errorRed.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.folder_off_outlined,
                    color: AppTheme.errorRed,
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _accessError!,
                      style: const TextStyle(
                        color: AppTheme.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: _selectRomFolder,
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.primaryOrange,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 32),
                    ),
                    child: const Text('Choose', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),

          // 1. Search Bar & Filter Chips (always accessible)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.space16,
              AppTheme.space8,
              AppTheme.space16,
              AppTheme.space8,
            ),
            child: TextField(
                controller: _searchController,
                onChanged: (val) => setState(() => _searchQuery = val),
                style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Search games...',
                  hintStyle: const TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 14,
                  ),
                  prefixIcon: const Icon(
                    Icons.search,
                    color: AppTheme.textMuted,
                    size: 20,
                  ),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(
                            Icons.clear,
                            color: AppTheme.textMuted,
                            size: 18,
                          ),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: AppTheme.surface,
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 12,
                  ),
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
                    borderSide: const BorderSide(color: AppTheme.primaryOrange),
                  ),
                ),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.space16,
                vertical: 4,
              ),
              child: Row(
                children: [
                  _buildFilterChip(
                    label: 'All',
                    isSelected: _filterPlatform == null,
                    onSelected: () => setState(() => _filterPlatform = null),
                  ),
                  const SizedBox(width: 8),
                  _buildFilterChip(
                    label: 'GBA',
                    isSelected: _filterPlatform == PlatformType.gba,
                    onSelected: () => setState(
                      () => _filterPlatform = _filterPlatform == PlatformType.gba
                          ? null
                          : PlatformType.gba,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildFilterChip(
                    label: 'NDS',
                    isSelected: _filterPlatform == PlatformType.nds,
                    onSelected: () => setState(
                      () => _filterPlatform = _filterPlatform == PlatformType.nds
                          ? null
                          : PlatformType.nds,
                    ),
                  ),
                ],
              ),
            ),

          // 2. Game Library Grid
          Expanded(
            child: _isLoading
                ? const Center(
                    child: AppLoadingIndicator(
                      size: LoadingSize.large,
                      label: 'Loading library...',
                    ),
                  )
                : !_settingsService.hasRomFolder && _games.isEmpty
                    ? EmptyState(
                        customIcon: Image.asset(
                          'assets/images/oarfish_small.png',
                          width: 44,
                          height: 44,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.folder_open_rounded,
                            size: 28,
                            color: AppTheme.primaryOrange,
                          ),
                        ),
                        title: 'Select ROM Folder',
                        message:
                            'Oarfish scans your chosen folder for .gba and .nds games and stores battery saves right next to them.',
                        actionLabel: 'Select Folder',
                        onAction: _selectRomFolder,
                      )
                    : _accessError != null && _games.isEmpty
                        ? EmptyState(
                            icon: Icons.folder_off_outlined,
                            title: 'Folder Inaccessible',
                            message: _accessError!,
                            actionLabel: 'Select Folder',
                            onAction: _selectRomFolder,
                          )
                        : filtered.isEmpty
                            ? EmptyState(
                                customIcon: Image.asset(
                                  'assets/images/oarfish_small.png',
                                  width: 44,
                                  height: 44,
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, _, _) => const Icon(
                                    Icons.videogame_asset_outlined,
                                    size: 28,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                title: _games.isEmpty
                                    ? 'No Games Found'
                                    : 'No Matching Games',
                                message: _games.isEmpty
                                    ? 'Place .gba or .nds files in your ROM folder, then refresh.'
                                    : 'Try adjusting your search or platform filter.',
                                actionLabel:
                                    _games.isEmpty ? 'Refresh' : null,
                                onAction: _games.isEmpty
                                    ? () => _scanRomFolder(showSummaryToast: true)
                                    : null,
                              )
                            : LayoutBuilder(
                                builder: (context, constraints) {
                                  final width = constraints.maxWidth;
                                  final crossAxisCount = width > 900
                                      ? 5
                                      : width > 650
                                          ? 4
                                          : width > 420
                                              ? 3
                                              : 2;
                                  return GridView.builder(
                                    padding: const EdgeInsets.all(
                                      AppTheme.space16,
                                    ),
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: crossAxisCount,
                                      crossAxisSpacing: AppTheme.space12,
                                      mainAxisSpacing: AppTheme.space12,
                                      childAspectRatio: 0.72,
                                    ),
                                    itemCount: filtered.length,
                                    itemBuilder: (context, index) {
                                      final game = filtered[index];
                                      return GameCard(
                                        game: game,
                                        occupiedSlotCount:
                                            _occupiedSlotCounts[game.id] ?? 0,
                                        onTap: () => _openGameDetails(game),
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
    return GestureDetector(
      onTap: onSelected,
      child: AnimatedContainer(
        duration: AppMotion.durationFast,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected
              ? AppTheme.primaryOrange.withValues(alpha: 0.16)
              : AppTheme.surface,
          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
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
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
