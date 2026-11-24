import 'platform_type.dart';

class Game {
  final String id;
  final String title;
  final String romPath;
  final PlatformType platform;
  final String romHash; // SHA-256
  final String? gameCode; // e.g. BPRE, CPUJ
  final String? artworkPath;
  final int fileSize;
  final DateTime createdAt;
  final DateTime? lastPlayedAt;
  final bool isInLibrary;

  const Game({
    required this.id,
    required this.title,
    required this.romPath,
    required this.platform,
    required this.romHash,
    this.gameCode,
    this.artworkPath,
    required this.fileSize,
    required this.createdAt,
    this.lastPlayedAt,
    this.isInLibrary = true,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'rom_path': romPath,
      'platform': platform.name,
      'rom_hash': romHash,
      'game_code': gameCode,
      'artwork_path': artworkPath,
      'file_size': fileSize,
      'created_at': createdAt.toIso8601String(),
      'last_played_at': lastPlayedAt?.toIso8601String(),
      'is_in_library': isInLibrary ? 1 : 0,
    };
  }

  factory Game.fromMap(Map<String, dynamic> map) {
    return Game(
      id: map['id'] as String,
      title: map['title'] as String,
      romPath: map['rom_path'] as String,
      platform: PlatformType.fromString(map['platform'] as String),
      romHash: map['rom_hash'] as String,
      gameCode: map['game_code'] as String?,
      artworkPath: map['artwork_path'] as String?,
      fileSize: map['file_size'] as int,
      createdAt: DateTime.parse(map['created_at'] as String),
      lastPlayedAt: map['last_played_at'] != null
          ? DateTime.parse(map['last_played_at'] as String)
          : null,
      isInLibrary: (map['is_in_library'] as int? ?? 1) == 1,
    );
  }

  Game copyWith({
    String? title,
    String? romPath,
    PlatformType? platform,
    String? romHash,
    String? gameCode,
    String? artworkPath,
    int? fileSize,
    DateTime? createdAt,
    DateTime? lastPlayedAt,
    bool? isInLibrary,
  }) {
    return Game(
      id: id,
      title: title ?? this.title,
      romPath: romPath ?? this.romPath,
      platform: platform ?? this.platform,
      romHash: romHash ?? this.romHash,
      gameCode: gameCode ?? this.gameCode,
      artworkPath: artworkPath ?? this.artworkPath,
      fileSize: fileSize ?? this.fileSize,
      createdAt: createdAt ?? this.createdAt,
      lastPlayedAt: lastPlayedAt ?? this.lastPlayedAt,
      isInLibrary: isInLibrary ?? this.isInLibrary,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Game && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'Game(id: $id, title: $title, platform: ${platform.shortName})';
}
