/// Sync status for locally persisted GPS coordinates.
enum LocationSyncStatus {
  pending,
  synced,
}

/// A single GPS coordinate record with preserved original timestamp and
/// idempotent record ID.
class LocationRecord {
  const LocationRecord({
    required this.id,
    required this.pairId,
    required this.transmitterUserId,
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.recordedAt,
    this.syncStatus = LocationSyncStatus.pending,
    this.sequenceNumber,
    this.speed,
    this.altitude,
  });

  final String id;
  final String pairId;
  final String transmitterUserId;
  final double latitude;
  final double longitude;
  final double accuracy;
  final DateTime recordedAt;
  final LocationSyncStatus syncStatus;
  final int? sequenceNumber;
  final double? speed;
  final double? altitude;

  bool get isValid {
    if (id.trim().isEmpty || pairId.trim().isEmpty) return false;
    if (!latitude.isFinite || latitude < -90 || latitude > 90) return false;
    if (!longitude.isFinite || longitude < -180 || longitude > 180) return false;
    if (latitude == 0.0 && longitude == 0.0) return false;
    if (!accuracy.isFinite || accuracy < 0 || accuracy > 50000) return false;
    return true;
  }

  LocationRecord copyWith({LocationSyncStatus? syncStatus}) {
    return LocationRecord(
      id: id,
      pairId: pairId,
      transmitterUserId: transmitterUserId,
      latitude: latitude,
      longitude: longitude,
      accuracy: accuracy,
      recordedAt: recordedAt,
      syncStatus: syncStatus ?? this.syncStatus,
    );
  }

  Map<String, dynamic> toApiJson() => <String, dynamic>{
        'id': id,
        'pairId': pairId,
        'transmitterUserId': transmitterUserId,
        'latitude': latitude,
        'longitude': longitude,
        'accuracy': accuracy,
        'recordedAt': recordedAt.toUtc().toIso8601String(),
        if (sequenceNumber != null) 'sequenceNumber': sequenceNumber,
        if (speed != null) 'speed': speed,
        if (altitude != null) 'altitude': altitude,
      };

  factory LocationRecord.fromApiJson(Map<String, dynamic> map) {
    return LocationRecord(
      id: map['id'] as String,
      pairId: map['pairId'] as String,
      transmitterUserId: map['transmitterUserId'] as String,
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      accuracy: (map['accuracy'] as num).toDouble(),
      recordedAt: DateTime.parse(map['recordedAt'] as String).toUtc(),
      syncStatus: (map['syncStatus'] as String?) == 'synced'
          ? LocationSyncStatus.synced
          : LocationSyncStatus.pending,
    );
  }

  Map<String, dynamic> toDbMap() => <String, dynamic>{
        'id': id,
        'pair_id': pairId,
        'transmitter_user_id': transmitterUserId,
        'latitude': latitude,
        'longitude': longitude,
        'accuracy': accuracy,
        'recorded_at': recordedAt.toUtc().toIso8601String(),
        'sync_status': syncStatus.name,
      };

  factory LocationRecord.fromDbMap(Map<String, dynamic> map) {
    return LocationRecord(
      id: map['id'] as String,
      pairId: map['pair_id'] as String,
      transmitterUserId: map['transmitter_user_id'] as String,
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      accuracy: (map['accuracy'] as num).toDouble(),
      recordedAt: DateTime.parse(map['recorded_at'] as String).toUtc(),
      syncStatus: (map['sync_status'] as String?) == 'synced'
          ? LocationSyncStatus.synced
          : LocationSyncStatus.pending,
    );
  }
}

/// D1 free-tier quota snapshot returned by `GET /location/quota`.
class D1QuotaStatus {
  const D1QuotaStatus({
    required this.dailyWriteLimit,
    required this.accountRowsWrittenToday,
    required this.remainingDailyWrites,
    required this.databaseSizeBytes,
    required this.storageLimitBytes,
    required this.writeUsagePct,
    required this.warningLevel,
    required this.historyUploadsAllowed,
  });

  final int dailyWriteLimit;
  final int accountRowsWrittenToday;
  final int remainingDailyWrites;
  final int databaseSizeBytes;
  final int storageLimitBytes;
  final double writeUsagePct;
  final String warningLevel;
  final bool historyUploadsAllowed;

  factory D1QuotaStatus.fromJson(Map<String, dynamic> json) {
    return D1QuotaStatus(
      dailyWriteLimit: (json['dailyWriteLimit'] as num?)?.toInt() ?? 100000,
      accountRowsWrittenToday:
          (json['accountRowsWrittenToday'] as num?)?.toInt() ?? 0,
      remainingDailyWrites:
          (json['remainingDailyWrites'] as num?)?.toInt() ?? 100000,
      databaseSizeBytes: (json['databaseSizeBytes'] as num?)?.toInt() ?? 0,
      storageLimitBytes:
          (json['storageLimitBytes'] as num?)?.toInt() ?? 500000000,
      writeUsagePct: (json['writeUsagePct'] as num?)?.toDouble() ?? 0.0,
      warningLevel: json['warningLevel'] as String? ?? 'GREEN',
      historyUploadsAllowed: json['historyUploadsAllowed'] as bool? ?? true,
    );
  }
}
