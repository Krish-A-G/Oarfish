import 'dart:io';
import 'package:flutter/material.dart';
import '../core/theme/app_motion.dart';
import '../core/theme/app_theme.dart';

enum LoadingSize { small, medium, large }

/// Standardized, reusable loading indicator matching Oarfish's dark gaming aesthetic.
class AppLoadingIndicator extends StatelessWidget {
  final LoadingSize size;
  final String? label;
  final String? sublabel;
  final Color? color;

  const AppLoadingIndicator({
    super.key,
    this.size = LoadingSize.medium,
    this.label,
    this.sublabel,
    this.color,
  });

  double get _dimension {
    switch (size) {
      case LoadingSize.small:
        return 18.0;
      case LoadingSize.medium:
        return 28.0;
      case LoadingSize.large:
        return 42.0;
    }
  }

  double get _strokeWidth {
    switch (size) {
      case LoadingSize.small:
        return 2.0;
      case LoadingSize.medium:
        return 2.6;
      case LoadingSize.large:
        return 3.2;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ringColor = color ?? AppTheme.primaryOrange;

    final isTest = Platform.environment.containsKey('FLUTTER_TEST');

    final indicator = SizedBox(
      width: _dimension,
      height: _dimension,
      child: CircularProgressIndicator(
        value: isTest ? 0.75 : null,
        strokeWidth: _strokeWidth,
        valueColor: AlwaysStoppedAnimation<Color>(ringColor),
        backgroundColor: AppTheme.surfaceVariant,
      ),
    );

    if (label == null && sublabel == null) {
      return indicator;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        indicator,
        if (label != null) ...[
          const SizedBox(height: 14),
          AnimatedSwitcher(
            duration: AppMotion.durationFast,
            child: Text(
              label!,
              key: ValueKey(label),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.3,
              ),
            ),
          ),
        ],
        if (sublabel != null) ...[
          const SizedBox(height: 4),
          AnimatedSwitcher(
            duration: AppMotion.durationFast,
            child: Text(
              sublabel!,
              key: ValueKey(sublabel),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.textMuted,
                fontSize: 11,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
