enum ControlLayoutMode {
  classic,
  dualJoystick,
  povJoystick;

  String get displayName {
    switch (this) {
      case ControlLayoutMode.classic:
        return 'Classic';
      case ControlLayoutMode.dualJoystick:
        return 'Dual Joystick';
      case ControlLayoutMode.povJoystick:
        return 'POV Joystick + Buttons';
    }
  }

  String get shortLabel {
    switch (this) {
      case ControlLayoutMode.classic:
        return 'Classic';
      case ControlLayoutMode.dualJoystick:
        return 'Dual Stick';
      case ControlLayoutMode.povJoystick:
        return 'POV + Pad';
    }
  }

  static ControlLayoutMode fromString(String? value) {
    switch (value) {
      case 'dualJoystick':
        return ControlLayoutMode.dualJoystick;
      case 'povJoystick':
        return ControlLayoutMode.povJoystick;
      case 'classic':
      default:
        return ControlLayoutMode.classic;
    }
  }
}

enum PovMappingMode {
  shoulderAndFace, // Horizontal -> L/R, Vertical -> X/Y (ideal for GBA/NDS camera rotation)
  faceButtons,     // Up/Down/Left/Right -> X/B/Y/A
  touchscreenDrag; // Drives DS bottom-screen camera drag around center

  String get displayName {
    switch (this) {
      case PovMappingMode.shoulderAndFace:
        return 'L/R + X/Y Camera';
      case PovMappingMode.faceButtons:
        return 'A/B/X/Y Camera';
      case PovMappingMode.touchscreenDrag:
        return 'DS Touch Camera';
    }
  }

  static PovMappingMode fromString(String? value) {
    switch (value) {
      case 'faceButtons':
        return PovMappingMode.faceButtons;
      case 'touchscreenDrag':
        return PovMappingMode.touchscreenDrag;
      case 'shoulderAndFace':
      default:
        return PovMappingMode.shoulderAndFace;
    }
  }
}

enum ControlElement {
  dpad,
  actionCluster,
  startSelect,
  lShoulder,
  rShoulder,
  povJoystick,
  leftJoystick,
  movementButtons,
  selectButton,
  startButton,
}

class ElementLayout {
  final double normalizedX; // 0.0 to 1.0 (relative to available width)
  final double normalizedY; // 0.0 to 1.0 (relative to available height)
  final double scale; // 0.7 to 1.4

  const ElementLayout({
    required this.normalizedX,
    required this.normalizedY,
    this.scale = 1.0,
  });

  ElementLayout copyWith({
    double? normalizedX,
    double? normalizedY,
    double? scale,
  }) {
    return ElementLayout(
      normalizedX: normalizedX ?? this.normalizedX,
      normalizedY: normalizedY ?? this.normalizedY,
      scale: scale ?? this.scale,
    );
  }

  Map<String, dynamic> toJson() => {
        'x': normalizedX,
        'y': normalizedY,
        's': scale,
      };

  factory ElementLayout.fromJson(Map<String, dynamic> json) => ElementLayout(
        normalizedX: (json['x'] as num).toDouble(),
        normalizedY: (json['y'] as num).toDouble(),
        scale: ((json['s'] ?? 1.0) as num).toDouble(),
      );
}

class ControlLayoutProfile {
  final Map<ControlElement, ElementLayout> elements;

  const ControlLayoutProfile({required this.elements});

  ElementLayout getLayout(ControlElement element, ElementLayout fallback) {
    return elements[element] ?? fallback;
  }

  ControlLayoutProfile copyWithElement(ControlElement element, ElementLayout layout) {
    final updated = Map<ControlElement, ElementLayout>.from(elements);
    updated[element] = layout;
    return ControlLayoutProfile(elements: updated);
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{};
    elements.forEach((key, val) {
      map[key.name] = val.toJson();
    });
    return map;
  }

  factory ControlLayoutProfile.fromJson(Map<String, dynamic> json) {
    final elements = <ControlElement, ElementLayout>{};
    for (final elem in ControlElement.values) {
      if (json.containsKey(elem.name) && json[elem.name] is Map) {
        elements[elem] = ElementLayout.fromJson(
            Map<String, dynamic>.from(json[elem.name] as Map));
      }
    }
    return ControlLayoutProfile(elements: elements);
  }

  static ControlLayoutProfile defaultPortrait() {
    return const ControlLayoutProfile(elements: {
      ControlElement.dpad: ElementLayout(normalizedX: 0.20, normalizedY: 0.55, scale: 1.0),
      ControlElement.actionCluster: ElementLayout(normalizedX: 0.80, normalizedY: 0.55, scale: 1.0),
      ControlElement.startSelect: ElementLayout(normalizedX: 0.50, normalizedY: 0.88, scale: 1.0),
      ControlElement.lShoulder: ElementLayout(normalizedX: 0.15, normalizedY: 0.15, scale: 1.0),
      ControlElement.rShoulder: ElementLayout(normalizedX: 0.85, normalizedY: 0.15, scale: 1.0),
    });
  }

  static ControlLayoutProfile defaultLandscape() {
    return const ControlLayoutProfile(elements: {
      ControlElement.dpad: ElementLayout(normalizedX: 0.50, normalizedY: 0.50, scale: 1.0),
      ControlElement.actionCluster: ElementLayout(normalizedX: 0.50, normalizedY: 0.50, scale: 1.0),
      ControlElement.startSelect: ElementLayout(normalizedX: 0.50, normalizedY: 0.92, scale: 0.9),
      ControlElement.lShoulder: ElementLayout(normalizedX: 0.28, normalizedY: 0.10, scale: 1.0),
      ControlElement.rShoulder: ElementLayout(normalizedX: 0.72, normalizedY: 0.10, scale: 1.0),
      ControlElement.selectButton: ElementLayout(normalizedX: 0.50, normalizedY: 0.90, scale: 1.0),
      ControlElement.startButton: ElementLayout(normalizedX: 0.34, normalizedY: 0.90, scale: 1.0),
    });
  }

  static ControlLayoutProfile defaultPortraitForMode(ControlLayoutMode mode) {
    switch (mode) {
      case ControlLayoutMode.dualJoystick:
        return const ControlLayoutProfile(elements: {
          ControlElement.leftJoystick: ElementLayout(normalizedX: 0.19, normalizedY: 0.55, scale: 1.0),
          ControlElement.actionCluster: ElementLayout(normalizedX: 0.50, normalizedY: 0.55, scale: 1.0),
          ControlElement.povJoystick: ElementLayout(normalizedX: 0.81, normalizedY: 0.55, scale: 1.0),
          ControlElement.startSelect: ElementLayout(normalizedX: 0.50, normalizedY: 0.88, scale: 1.0),
          ControlElement.lShoulder: ElementLayout(normalizedX: 0.15, normalizedY: 0.15, scale: 1.0),
          ControlElement.rShoulder: ElementLayout(normalizedX: 0.85, normalizedY: 0.15, scale: 1.0),
        });
      case ControlLayoutMode.povJoystick:
        return const ControlLayoutProfile(elements: {
          ControlElement.movementButtons: ElementLayout(normalizedX: 0.19, normalizedY: 0.55, scale: 1.0),
          ControlElement.actionCluster: ElementLayout(normalizedX: 0.50, normalizedY: 0.55, scale: 1.0),
          ControlElement.povJoystick: ElementLayout(normalizedX: 0.81, normalizedY: 0.55, scale: 1.0),
          ControlElement.startSelect: ElementLayout(normalizedX: 0.50, normalizedY: 0.88, scale: 1.0),
          ControlElement.lShoulder: ElementLayout(normalizedX: 0.15, normalizedY: 0.15, scale: 1.0),
          ControlElement.rShoulder: ElementLayout(normalizedX: 0.85, normalizedY: 0.15, scale: 1.0),
        });
      case ControlLayoutMode.classic:
        return defaultPortrait();
    }
  }

  static ControlLayoutProfile defaultLandscapeForMode(ControlLayoutMode mode) {
    switch (mode) {
      case ControlLayoutMode.dualJoystick:
        return const ControlLayoutProfile(elements: {
          ControlElement.leftJoystick: ElementLayout(normalizedX: 0.50, normalizedY: 0.50, scale: 1.0),
          ControlElement.povJoystick: ElementLayout(normalizedX: 0.50, normalizedY: 0.36, scale: 1.0),
          ControlElement.actionCluster: ElementLayout(normalizedX: 0.50, normalizedY: 0.72, scale: 1.0),
          ControlElement.lShoulder: ElementLayout(normalizedX: 0.28, normalizedY: 0.10, scale: 1.0),
          ControlElement.rShoulder: ElementLayout(normalizedX: 0.72, normalizedY: 0.10, scale: 1.0),
          ControlElement.selectButton: ElementLayout(normalizedX: 0.50, normalizedY: 0.90, scale: 1.0),
          ControlElement.startButton: ElementLayout(normalizedX: 0.34, normalizedY: 0.90, scale: 1.0),
        });
      case ControlLayoutMode.povJoystick:
        return const ControlLayoutProfile(elements: {
          ControlElement.movementButtons: ElementLayout(normalizedX: 0.50, normalizedY: 0.50, scale: 1.0),
          ControlElement.povJoystick: ElementLayout(normalizedX: 0.50, normalizedY: 0.36, scale: 1.0),
          ControlElement.actionCluster: ElementLayout(normalizedX: 0.50, normalizedY: 0.72, scale: 1.0),
          ControlElement.lShoulder: ElementLayout(normalizedX: 0.28, normalizedY: 0.10, scale: 1.0),
          ControlElement.rShoulder: ElementLayout(normalizedX: 0.72, normalizedY: 0.10, scale: 1.0),
          ControlElement.selectButton: ElementLayout(normalizedX: 0.50, normalizedY: 0.90, scale: 1.0),
          ControlElement.startButton: ElementLayout(normalizedX: 0.34, normalizedY: 0.90, scale: 1.0),
        });
      case ControlLayoutMode.classic:
        return defaultLandscape();
    }
  }
}

class ControlLayoutConfig {
  final ControlLayoutProfile portrait;
  final ControlLayoutProfile landscape;

  const ControlLayoutConfig({
    required this.portrait,
    required this.landscape,
  });

  ControlLayoutConfig copyWith({
    ControlLayoutProfile? portrait,
    ControlLayoutProfile? landscape,
  }) {
    return ControlLayoutConfig(
      portrait: portrait ?? this.portrait,
      landscape: landscape ?? this.landscape,
    );
  }

  Map<String, dynamic> toJson() => {
        'portrait': portrait.toJson(),
        'landscape': landscape.toJson(),
      };

  factory ControlLayoutConfig.fromJson(
    Map<String, dynamic> json, {
    ControlLayoutMode mode = ControlLayoutMode.classic,
  }) {
    final portMap = json['portrait'] is Map
        ? Map<String, dynamic>.from(json['portrait'] as Map)
        : null;
    final landMap = json['landscape'] is Map
        ? Map<String, dynamic>.from(json['landscape'] as Map)
        : null;
    return ControlLayoutConfig(
      portrait: portMap != null
          ? ControlLayoutProfile.fromJson(portMap)
          : ControlLayoutProfile.defaultPortraitForMode(mode),
      landscape: landMap != null
          ? ControlLayoutProfile.fromJson(landMap)
          : ControlLayoutProfile.defaultLandscapeForMode(mode),
    );
  }

  static ControlLayoutConfig defaults() {
    return ControlLayoutConfig(
      portrait: ControlLayoutProfile.defaultPortrait(),
      landscape: ControlLayoutProfile.defaultLandscape(),
    );
  }

  static ControlLayoutConfig defaultsForMode(ControlLayoutMode mode) {
    return ControlLayoutConfig(
      portrait: ControlLayoutProfile.defaultPortraitForMode(mode),
      landscape: ControlLayoutProfile.defaultLandscapeForMode(mode),
    );
  }
}
