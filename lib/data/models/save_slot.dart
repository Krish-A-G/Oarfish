class SaveSlot {
  final String id; // format: "${gameId}_slot_${slotNumber}"
  final String gameId;
  final int slotNumber; // Dynamic instance number >= 1 (unlimited)
  final String batterySavePath;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int playtimeSeconds;
  final bool isOccupied;

  const SaveSlot({
    required this.id,
    required this.gameId,
    required this.slotNumber,
    required this.batterySavePath,
    required this.createdAt,
    required this.updatedAt,
    this.playtimeSeconds = 0,
    this.isOccupied = false,
  });

  String get displayName => 'Instance $slotNumber';

  String get saveFileDisplayName {
    if (batterySavePath.startsWith('safsave::')) {
      final sep = batterySavePath.lastIndexOf('::');
      if (sep >= 0 && sep + 2 < batterySavePath.length) {
        return batterySavePath.substring(sep + 2);
      }
    }
    final slash = batterySavePath.lastIndexOf(RegExp(r'[/\\]'));
    return slash >= 0 ? batterySavePath.substring(slash + 1) : batterySavePath;
  }

  String get formattedPlaytime {
    final hours = playtimeSeconds ~/ 3600;
    final minutes = (playtimeSeconds % 3600) ~/ 60;
    final seconds = playtimeSeconds % 60;
    if (hours > 0) {
      return '${hours}h ${minutes.toString().padLeft(2, '0')}m';
    }
    return '${minutes}m ${seconds.toString().padLeft(2, '0')}s';
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'game_id': gameId,
      'slot_number': slotNumber,
      'battery_save_path': batterySavePath,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'playtime_seconds': playtimeSeconds,
      'is_occupied': isOccupied ? 1 : 0,
    };
  }

  factory SaveSlot.fromMap(Map<String, dynamic> map) {
    return SaveSlot(
      id: map['id'] as String,
      gameId: map['game_id'] as String,
      slotNumber: map['slot_number'] as int,
      batterySavePath: map['battery_save_path'] as String,
      createdAt: DateTime.parse(map['created_at'] as String),
      updatedAt: DateTime.parse(map['updated_at'] as String),
      playtimeSeconds: (map['playtime_seconds'] as int?) ?? 0,
      isOccupied: (map['is_occupied'] as int?) == 1,
    );
  }

  SaveSlot copyWith({
    String? batterySavePath,
    DateTime? updatedAt,
    int? playtimeSeconds,
    bool? isOccupied,
  }) {
    return SaveSlot(
      id: id,
      gameId: gameId,
      slotNumber: slotNumber,
      batterySavePath: batterySavePath ?? this.batterySavePath,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      playtimeSeconds: playtimeSeconds ?? this.playtimeSeconds,
      isOccupied: isOccupied ?? this.isOccupied,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SaveSlot && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'SaveSlot(slot: $slotNumber, occupied: $isOccupied)';
}
