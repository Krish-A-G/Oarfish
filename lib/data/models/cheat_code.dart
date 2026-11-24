enum CheatType {
  gameShark,
  actionReplay,
  codeBreaker;

  String get label {
    switch (this) {
      case CheatType.gameShark:
        return 'GameShark';
      case CheatType.actionReplay:
        return 'Action Replay';
      case CheatType.codeBreaker:
        return 'CodeBreaker';
    }
  }

  static CheatType fromString(String str) {
    for (final val in CheatType.values) {
      if (val.name == str) return val;
    }
    return CheatType.actionReplay;
  }
}

class CheatCode {
  final String id;
  final String gameHash;
  final String name;
  final String code;
  final CheatType type;
  final bool isEnabled;

  const CheatCode({
    required this.id,
    required this.gameHash,
    required this.name,
    required this.code,
    required this.type,
    this.isEnabled = true,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'game_hash': gameHash,
      'name': name,
      'code': code,
      'type': type.name,
      'is_enabled': isEnabled ? 1 : 0,
    };
  }

  factory CheatCode.fromMap(Map<String, dynamic> map) {
    return CheatCode(
      id: map['id'] as String,
      gameHash: map['game_hash'] as String,
      name: map['name'] as String,
      code: map['code'] as String,
      type: CheatType.fromString(map['type'] as String),
      isEnabled: (map['is_enabled'] as int?) == 1,
    );
  }

  CheatCode copyWith({
    String? name,
    String? code,
    CheatType? type,
    bool? isEnabled,
  }) {
    return CheatCode(
      id: id,
      gameHash: gameHash,
      name: name ?? this.name,
      code: code ?? this.code,
      type: type ?? this.type,
      isEnabled: isEnabled ?? this.isEnabled,
    );
  }
}
