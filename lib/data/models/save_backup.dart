enum BackupType {
  manual,
  preImport,
  autosave,
  periodic,
  resetSafety;

  String get label {
    switch (this) {
      case BackupType.manual:
        return 'Manual Backup';
      case BackupType.preImport:
        return 'Pre-Import Snapshot';
      case BackupType.autosave:
        return 'Autosave Checkpoint';
      case BackupType.periodic:
        return 'Periodic Snapshot';
      case BackupType.resetSafety:
        return 'Pre-Reset Safety Backup';
    }
  }

  static BackupType fromString(String str) {
    for (final val in BackupType.values) {
      if (val.name == str) return val;
    }
    return BackupType.manual;
  }
}

class SaveBackup {
  final String id;
  final String slotId; // links to SaveSlot.id
  final String backupPath;
  final BackupType backupType;
  final int fileSize;
  final String sha256Hash;
  final DateTime createdAt;

  const SaveBackup({
    required this.id,
    required this.slotId,
    required this.backupPath,
    required this.backupType,
    required this.fileSize,
    required this.sha256Hash,
    required this.createdAt,
  });

  /// Compatibility alias for backupPath
  String get filePath => backupPath;

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'slot_id': slotId,
      'backup_path': backupPath,
      'backup_type': backupType.name,
      'file_size': fileSize,
      'sha256_hash': sha256Hash,
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory SaveBackup.fromMap(Map<String, dynamic> map) {
    return SaveBackup(
      id: map['id'] as String,
      slotId: map['slot_id'] as String,
      backupPath: map['backup_path'] as String,
      backupType: BackupType.fromString(map['backup_type'] as String),
      fileSize: map['file_size'] as int,
      sha256Hash: map['sha256_hash'] as String,
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SaveBackup && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
