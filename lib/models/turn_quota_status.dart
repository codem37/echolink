/// Server-authoritative monthly TURN quota status returned by `GET /turn-status`.
enum TurnWarningLevel {
  green,
  orange,
  red,
  stopped,
}

class TurnQuotaStatus {
  const TurnQuotaStatus({
    required this.monthlyLimitGB,
    required this.usedGB,
    required this.remainingGB,
    required this.warningLevel,
    required this.turnAvailable,
    required this.relayEnabled,
    required this.resetAt,
    this.lastUpdatedAt,
    this.reason,
  });

  final double monthlyLimitGB;
  final double usedGB;
  final double remainingGB;
  final TurnWarningLevel warningLevel;
  final bool turnAvailable;
  final bool relayEnabled;
  final DateTime resetAt;
  final DateTime? lastUpdatedAt;
  final String? reason;

  double get progressFraction {
    if (monthlyLimitGB <= 0) return 0;
    return (usedGB / monthlyLimitGB).clamp(0.0, 1.0);
  }

  factory TurnQuotaStatus.fromJson(Map<String, dynamic> json) {
    final levelStr = (json['warningLevel'] as String? ?? 'GREEN').toUpperCase();
    final level = switch (levelStr) {
      'ORANGE' => TurnWarningLevel.orange,
      'RED' => TurnWarningLevel.red,
      'STOPPED' => TurnWarningLevel.stopped,
      _ => TurnWarningLevel.green,
    };

    return TurnQuotaStatus(
      monthlyLimitGB: (json['monthlyLimitGB'] as num?)?.toDouble() ?? 800,
      usedGB: (json['usedGB'] as num?)?.toDouble() ?? 0,
      remainingGB: (json['remainingGB'] as num?)?.toDouble() ?? 800,
      warningLevel: level,
      turnAvailable: json['turnAvailable'] as bool? ?? false,
      relayEnabled: json['relayEnabled'] as bool? ?? false,
      resetAt: DateTime.tryParse(json['resetAt'] as String? ?? '') ??
          DateTime.utc(DateTime.now().year, DateTime.now().month + 1, 1),
      lastUpdatedAt: DateTime.tryParse(json['lastUpdatedAt'] as String? ?? ''),
      reason: json['reason'] as String?,
    );
  }
}
