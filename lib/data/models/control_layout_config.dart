enum ControlElement {
  dpad,
  actionCluster,
  startSelect,
  lShoulder,
  rShoulder,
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
      ControlElement.dpad: ElementLayout(normalizedX: 0.12, normalizedY: 0.72, scale: 1.0),
      ControlElement.actionCluster: ElementLayout(normalizedX: 0.88, normalizedY: 0.72, scale: 1.0),
      ControlElement.startSelect: ElementLayout(normalizedX: 0.50, normalizedY: 0.92, scale: 0.9),
      ControlElement.lShoulder: ElementLayout(normalizedX: 0.08, normalizedY: 0.22, scale: 1.0),
      ControlElement.rShoulder: ElementLayout(normalizedX: 0.92, normalizedY: 0.22, scale: 1.0),
    });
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

  factory ControlLayoutConfig.fromJson(Map<String, dynamic> json) {
    final portMap = json['portrait'] is Map ? Map<String, dynamic>.from(json['portrait'] as Map) : null;
    final landMap = json['landscape'] is Map ? Map<String, dynamic>.from(json['landscape'] as Map) : null;
    return ControlLayoutConfig(
      portrait: portMap != null ? ControlLayoutProfile.fromJson(portMap) : ControlLayoutProfile.defaultPortrait(),
      landscape: landMap != null ? ControlLayoutProfile.fromJson(landMap) : ControlLayoutProfile.defaultLandscape(),
    );
  }

  static ControlLayoutConfig defaults() {
    return ControlLayoutConfig(
      portrait: ControlLayoutProfile.defaultPortrait(),
      landscape: ControlLayoutProfile.defaultLandscape(),
    );
  }
}
