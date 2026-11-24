class SaveStateItem {
  final String id;
  final int instanceId;
  final int slotNumber; // 0..4, or -1 for quicksave
  final String filePath;
  final String coreIdentifier; // e.g. "mgba_0.10.3", "melonds_0.9.5"
  final String coreVersion;
  final DateTime timestamp;
  final int playtimeSeconds;

  const SaveStateItem({
    required this.id,
    required this.instanceId,
    required this.slotNumber,
    required this.filePath,
    required this.coreIdentifier,
    required this.coreVersion,
    required this.timestamp,
    required this.playtimeSeconds,
  });

  bool get isQuickSave => slotNumber == -1;

  String get displayTitle => isQuickSave ? 'Quick Save' : 'State Slot $slotNumber';

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'instance_id': instanceId,
      'slot_number': slotNumber,
      'file_path': filePath,
      'core_identifier': coreIdentifier,
      'core_version': coreVersion,
      'timestamp': timestamp.toIso8601String(),
      'playtime_seconds': playtimeSeconds,
    };
  }

  factory SaveStateItem.fromMap(Map<String, dynamic> map) {
    return SaveStateItem(
      id: map['id'] as String,
      instanceId: map['instance_id'] as int,
      slotNumber: map['slot_number'] as int,
      filePath: map['file_path'] as String,
      coreIdentifier: map['core_identifier'] as String,
      coreVersion: map['core_version'] as String,
      timestamp: DateTime.parse(map['timestamp'] as String),
      playtimeSeconds: (map['playtime_seconds'] as int?) ?? 0,
    );
  }
}
