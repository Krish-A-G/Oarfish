import 'package:flutter/material.dart';

/// Centralized motion tokens and transition builders for Oarfish.
/// Enforces a restrained, tactile gaming launcher feel with rapid, consistent easing.
class AppMotion {
  // 1. Durations
  /// Micro-interactions, button presses, focus shifts, icon transitions (120–160ms)
  static const Duration durationFast = Duration(milliseconds: 140);

  /// Dialogs, bottom sheets, tab transitions, filter chips (180–240ms)
  static const Duration durationMedium = Duration(milliseconds: 220);

  /// Major screen navigation, page pushes (240–300ms)
  static const Duration durationNavigation = Duration(milliseconds: 260);

  /// Seamless emulator boot cross-fade (180–220ms)
  static const Duration durationBootFade = Duration(milliseconds: 200);

  // 2. Easing Curves
  /// Fast, immediate entrance curve
  static const Curve curveEnter = Curves.easeOutCubic;

  /// Clean, decisive exit curve
  static const Curve curveExit = Curves.easeInCubic;

  /// Smooth state and geometry interpolation
  static const Curve curveStandard = Curves.easeInOutCubic;

  // 3. Page Transitions Builder for ThemeData
  static PageTransitionsTheme get pageTransitionsTheme {
    return const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: AppPageTransitionsBuilder(),
        TargetPlatform.iOS: AppPageTransitionsBuilder(),
        TargetPlatform.windows: AppPageTransitionsBuilder(),
        TargetPlatform.linux: AppPageTransitionsBuilder(),
        TargetPlatform.macOS: AppPageTransitionsBuilder(),
      },
    );
  }

  /// Creates a standard route transition with subtle slide and fade
  static PageRouteBuilder<T> createPageRoute<T>({
    required Widget page,
    RouteSettings? settings,
  }) {
    return PageRouteBuilder<T>(
      settings: settings,
      transitionDuration: durationNavigation,
      reverseTransitionDuration: durationMedium,
      pageBuilder: (context, animation, secondaryAnimation) => page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: curveEnter,
          reverseCurve: curveExit,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.03, 0.0),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
  }
}

/// Custom PageTransitionsBuilder applying Oarfish's subtle slide and fade motion.
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: AppMotion.curveEnter,
      reverseCurve: AppMotion.curveExit,
    );

    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.03, 0.0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}
