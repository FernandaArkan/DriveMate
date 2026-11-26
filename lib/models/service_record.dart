import 'dart:convert';
import 'package:crypto/crypto.dart';

class ServiceRecord {
  static const String genesisHash =
      '0000000000000000000000000000000000000000000000000000000000000000';
  static const String legacyGenesisHash =
      '00000000000000000000000000000000';

  ServiceRecord({
    this.id,
    this.serverId,
    this.userId,
    required this.vehicleId,
    this.localVehicleId,
    required this.title,
    required this.serviceType,
    required this.date,
    required this.mileage,
    required this.workshop,
    this.cost = 0,
    this.notes = '',
    this.status = 'Selesai',
    required this.prevHash,
    String? hash,
    this.timestamp,
    this.isSynced = 0,
    this.servicePlanId,
  }) : hash = hash ??
            calculateHash(
              vehicleId: vehicleId,
              title: title,
              serviceType: serviceType,
              date: date,
              mileage: mileage,
              workshop: workshop,
              cost: cost,
              notes: notes,
              status: status,
              prevHash: prevHash,
              timestamp: timestamp ?? date,
            );

  final int? id;
  final int? serverId;
  final int? userId;
  final int vehicleId;
  final int? localVehicleId;
  final String title;
  final String serviceType;
  final String date;
  final int mileage;
  final String workshop;
  final int cost;
  final String notes;
  final String status;
  final String prevHash;
  final String hash;
  final String? timestamp;
  final int isSynced;
  final int? servicePlanId;

  bool get isCompleted => status.trim().toLowerCase() == 'selesai';

  static String calculateHash({
    required int vehicleId,
    required String title,
    required String serviceType,
    required String date,
    required int mileage,
    required String workshop,
    required int cost,
    String notes = '',
    String status = 'Selesai',
    required String prevHash,
    required String timestamp,
  }) {
    final rawData =
        '$vehicleId|$title|$serviceType|$date|$mileage|$workshop|$cost|$notes|$status|$prevHash|$timestamp';
    final bytes = utf8.encode(rawData);
    return sha256.convert(bytes).toString();
  }

  /// Formula legacy (V1) tanpa notes & status untuk kompatibilitas data lama
  static String calculateLegacyHash({
    required int vehicleId,
    required String title,
    required String serviceType,
    required String date,
    required int mileage,
    required String workshop,
    required int cost,
    required String prevHash,
    required String timestamp,
  }) {
    final rawData =
        '$vehicleId|$title|$serviceType|$date|$mileage|$workshop|$cost|$prevHash|$timestamp';
    final bytes = utf8.encode(rawData);
    return sha256.convert(bytes).toString();
  }

  bool verifyHash({int? serverVehicleId}) {
    final candidateVehicleIds = <int>{
      vehicleId,
      if (serverVehicleId != null && serverVehicleId > 0) serverVehicleId,
      if (localVehicleId != null && localVehicleId! > 0) localVehicleId!,
    };

    for (final vid in candidateVehicleIds) {
      // 1. Verifikasi dengan formula terbaru (melindungi notes dan status)
      final expectedHash = calculateHash(
        vehicleId: vid,
        title: title,
        serviceType: serviceType,
        date: date,
        mileage: mileage,
        workshop: workshop,
        cost: cost,
        notes: notes,
        status: status,
        prevHash: prevHash,
        timestamp: timestamp ?? date,
      );
      if (hash == expectedHash) return true;

      // 2. Kompatibilitas mundur: verifikasi data lama dengan formula legacy
      final legacyHash = calculateLegacyHash(
        vehicleId: vid,
        title: title,
        serviceType: serviceType,
        date: date,
        mileage: mileage,
        workshop: workshop,
        cost: cost,
        prevHash: prevHash,
        timestamp: timestamp ?? date,
      );
      if (hash == legacyHash) return true;
    }

    return false;
  }

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      if (serverId != null) 'serverId': serverId,
      if (userId != null) 'userId': userId,
      'vehicleId': vehicleId,
      if (localVehicleId != null) 'localVehicleId': localVehicleId,
      'title': title,
      'serviceType': serviceType,
      'date': date,
      'mileage': mileage,
      'workshop': workshop,
      'cost': cost,
      'notes': notes,
      'status': status,
      'prevHash': prevHash,
      'hash': hash,
      'timestamp': timestamp ?? DateTime.now().toIso8601String(),
      'isSynced': isSynced,
      if (servicePlanId != null) 'servicePlanId': servicePlanId,
    };
  }

  Map<String, dynamic> toApiMap({
    required int userId,
    required int serverVehicleId,
  }) {
    return {
      'user_id': userId,
      'vehicle_id': serverVehicleId,
      'local_vehicle_id': localVehicleId ?? vehicleId,
      if (id != null) 'local_id': id,
      'title': title,
      'service_type': serviceType,
      'date': date,
      'mileage': mileage,
      'workshop': workshop,
      'cost': cost,
      'notes': notes,
      'status': status,
      'prev_hash': prevHash,
      'hash': hash,
      'timestamp': timestamp ?? date,
    };
  }

  factory ServiceRecord.fromMap(Map<String, dynamic> map) {
    int toInt(dynamic value, int fallback) {
      if (value == null) return fallback;
      if (value is int) return value;
      if (value is num) return value.toInt();
      return int.tryParse(value.toString()) ?? fallback;
    }

    int? toNullableInt(dynamic value) {
      if (value == null) return null;
      if (value is int) return value;
      if (value is num) return value.toInt();
      return int.tryParse(value.toString());
    }

    return ServiceRecord(
      id: toNullableInt(map['id']),
      serverId: toNullableInt(map['serverId'] ?? map['server_id']),
      userId: toNullableInt(map['userId'] ?? map['user_id']),
      vehicleId: toInt(map['vehicleId'] ?? map['vehicle_id'], 1),
      localVehicleId: toNullableInt(map['localVehicleId'] ?? map['local_vehicle_id']),
      title: (map['title'] ?? map['description'])?.toString() ?? '',
      serviceType:
          (map['serviceType'] ?? map['service_type'])?.toString() ?? 'Servis',
      date: (map['date'] ?? map['service_date'])?.toString() ?? '',
      mileage: toInt(map['mileage'], 0),
      workshop: map['workshop']?.toString() ?? '',
      cost: toInt(map['cost'], 0),
      notes: map['notes']?.toString() ?? '',
      status: map['status']?.toString() ?? 'Selesai',
      prevHash:
          (map['prevHash'] ?? map['prev_hash'])?.toString() ?? genesisHash,
      hash: map['hash']?.toString(),
      timestamp: map['timestamp']?.toString(),
      isSynced: toInt(map['isSynced'] ?? map['is_synced'], 0),
      servicePlanId: toNullableInt(map['servicePlanId'] ?? map['service_plan_id']),
    );
  }

  ServiceRecord copyWith({
    int? id,
    int? serverId,
    int? userId,
    int? vehicleId,
    int? localVehicleId,
    String? title,
    String? serviceType,
    String? date,
    int? mileage,
    String? workshop,
    int? cost,
    String? notes,
    String? status,
    String? prevHash,
    String? hash,
    String? timestamp,
    int? isSynced,
    int? servicePlanId,
  }) {
    return ServiceRecord(
      id: id ?? this.id,
      serverId: serverId ?? this.serverId,
      userId: userId ?? this.userId,
      vehicleId: vehicleId ?? this.vehicleId,
      localVehicleId: localVehicleId ?? this.localVehicleId,
      title: title ?? this.title,
      serviceType: serviceType ?? this.serviceType,
      date: date ?? this.date,
      mileage: mileage ?? this.mileage,
      workshop: workshop ?? this.workshop,
      cost: cost ?? this.cost,
      notes: notes ?? this.notes,
      status: status ?? this.status,
      prevHash: prevHash ?? this.prevHash,
      hash: hash ?? this.hash,
      timestamp: timestamp ?? this.timestamp,
      isSynced: isSynced ?? this.isSynced,
      servicePlanId: servicePlanId ?? this.servicePlanId,
    );
  }
}
