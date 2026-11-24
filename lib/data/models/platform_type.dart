enum PlatformType {
  gba,
  nds;

  String get displayName {
    switch (this) {
      case PlatformType.gba:
        return 'Game Boy Advance';
      case PlatformType.nds:
        return 'Nintendo DS';
    }
  }

  String get shortName {
    switch (this) {
      case PlatformType.gba:
        return 'GBA';
      case PlatformType.nds:
        return 'NDS';
    }
  }

  static PlatformType fromExtension(String ext) {
    final lower = ext.toLowerCase();
    if (lower == '.gba') return PlatformType.gba;
    if (lower == '.nds') return PlatformType.nds;
    throw ArgumentError('Unsupported ROM extension: $ext');
  }

  static PlatformType fromString(String str) {
    final lower = str.toLowerCase();
    if (lower == 'gba') return PlatformType.gba;
    if (lower == 'nds') return PlatformType.nds;
    return PlatformType.gba;
  }
}
