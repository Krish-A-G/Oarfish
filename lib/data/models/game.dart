import 'package:path/path.dart' as p;
import 'platform_type.dart';

class Game {
  final String id;
  final String title;
  final String romPath;
  final PlatformType platform;
  final String romHash; // Fast fingerprint or SHA-256
  final String? gameCode; // e.g. BPRE, CPUJ
  final String? artworkPath;
  final int fileSize;
  final DateTime createdAt;
  final DateTime? lastPlayedAt;
  final bool isInLibrary;

  // Folder-based library metadata (zero copy)
  final String? romDisplayName;
  final String? folderUri;
  final String? parentDocId;
  final String? relativePath;
  final int lastModifiedMs;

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
    this.romDisplayName,
    this.folderUri,
    this.parentDocId,
    this.relativePath,
    this.lastModifiedMs = 0,
  });

  bool get isSafUri => romPath.startsWith('content://');

  String get effectiveRomFileName {
    if (romDisplayName != null && romDisplayName!.isNotEmpty) {
      return romDisplayName!;
    }
    if (relativePath != null && relativePath!.isNotEmpty) {
      return p.basename(relativePath!);
    }
    if (romPath.isNotEmpty && !romPath.startsWith('content://')) {
      return p.basename(romPath);
    }
    return platform == PlatformType.nds ? '$title.nds' : '$title.gba';
  }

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
      'rom_display_name': romDisplayName,
      'folder_uri': folderUri,
      'parent_doc_id': parentDocId,
      'relative_path': relativePath,
      'last_modified_ms': lastModifiedMs,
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
      romDisplayName: map['rom_display_name'] as String?,
      folderUri: map['folder_uri'] as String?,
      parentDocId: map['parent_doc_id'] as String?,
      relativePath: map['relative_path'] as String?,
      lastModifiedMs: (map['last_modified_ms'] as int?) ?? 0,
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
    String? romDisplayName,
    String? folderUri,
    String? parentDocId,
    String? relativePath,
    int? lastModifiedMs,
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
      romDisplayName: romDisplayName ?? this.romDisplayName,
      folderUri: folderUri ?? this.folderUri,
      parentDocId: parentDocId ?? this.parentDocId,
      relativePath: relativePath ?? this.relativePath,
      lastModifiedMs: lastModifiedMs ?? this.lastModifiedMs,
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
