import 'dart:io';
import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import '../data/models/game.dart';
import '../data/models/platform_type.dart';
import 'glass_card.dart';
import 'platform_badge.dart';
import 'pressable_scale.dart';

class GameCard extends StatelessWidget {
  final Game game;
  final List<int>? assignedSlots;
  final int? occupiedSlotCount;
  final VoidCallback? onTap;
  final VoidCallback? onMoreOptions;

  const GameCard({
    super.key,
    required this.game,
    this.assignedSlots,
    this.occupiedSlotCount,
    this.onTap,
    this.onMoreOptions,
  });

  @override
  Widget build(BuildContext context) {
    final activeCount = occupiedSlotCount ?? assignedSlots?.length ?? 0;
    final isGba = game.platform == PlatformType.gba;
    final artworkPath = game.artworkPath;
    final hasArtwork = artworkPath != null &&
        artworkPath.isNotEmpty &&
        File(artworkPath).existsSync();

    return PressableScale(
      onTap: onTap,
      pressedScale: 0.98,
      child: GlassCard(
        padding: const EdgeInsets.all(AppTheme.space12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Cover Artwork Container (decoded bounded to display size)
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                  border: Border.all(
                    color: AppTheme.cardBorder,
                    width: 1.0,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasArtwork)
                      Image.file(
                        File(artworkPath),
                        fit: BoxFit.cover,
                        cacheWidth: 256,
                        cacheHeight: 256,
                        gaplessPlayback: true,
                        errorBuilder: (context, error, stack) => _buildFallbackIcon(isGba),
                      )
                    else
                      _buildFallbackIcon(isGba),

                    // Subtle vignette at bottom so save badge stays crisp over artwork
                    if (hasArtwork)
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.55),
                              ],
                              stops: const [0.55, 1.0],
                            ),
                          ),
                        ),
                      ),

                    // Top-Right Platform Badge
                    Positioned(
                      top: 8,
                      right: 8,
                      child: PlatformBadge(platform: game.platform, small: true),
                    ),

                    // Bottom-Left Active Slots Badge
                    Positioned(
                      bottom: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: activeCount > 0
                              ? AppTheme.primaryOrange.withValues(alpha: 0.22)
                              : AppTheme.surfaceVariant.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                          border: Border.all(
                            color: activeCount > 0
                                ? AppTheme.primaryOrange.withValues(alpha: 0.5)
                                : AppTheme.cardBorder,
                            width: 1.0,
                          ),
                        ),
                        child: Text(
                          activeCount > 0
                              ? (activeCount == 1 ? '1 Save' : '$activeCount Saves')
                              : 'No Saves',
                          style: TextStyle(
                            color: activeCount > 0 ? AppTheme.primaryOrange : AppTheme.textMuted,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 8),

            // 2. Title & Metadata
            Text(
              game.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 3),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    '${(game.fileSize / (1024 * 1024)).toStringAsFixed(1)} MB',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.textMuted,
                      fontSize: 11,
                    ),
                  ),
                ),
                if (onMoreOptions != null)
                  GestureDetector(
                    onTap: onMoreOptions,
                    child: const Padding(
                      padding: EdgeInsets.only(left: 4),
                      child: Icon(
                        Icons.more_horiz,
                        size: 18,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFallbackIcon(bool isGba) {
    return Center(
      child: Icon(
        isGba ? Icons.videogame_asset_outlined : Icons.stay_current_portrait_outlined,
        size: 38,
        color: AppTheme.textMuted.withValues(alpha: 0.35),
      ),
    );
  }
}
