import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import '../data/models/platform_type.dart';

class PlatformBadge extends StatelessWidget {
  final PlatformType platform;
  final bool small;

  const PlatformBadge({
    super.key,
    required this.platform,
    this.small = false,
  });

  @override
  Widget build(BuildContext context) {
    final isGba = platform == PlatformType.gba;
    final color = isGba ? AppTheme.platformGba : AppTheme.platformNds;
    final label = isGba ? 'GBA' : 'NDS';

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: small ? 6 : 8,
        vertical: small ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        border: Border.all(color: color.withValues(alpha: 0.4), width: 1.0),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: small ? 10 : 11,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}
