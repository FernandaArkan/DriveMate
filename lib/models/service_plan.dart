class ServicePlanStatus {
  static const String planned = 'Direncanakan';
  static const String completed = 'Selesai';
  static const String cancelled = 'Dibatalkan';

  static const List<String> all = [planned, completed, cancelled];
}

class ServicePlan {
  ServicePlan({
    this.id,
    this.serverId,
    this.localId,
    required this.userId,
    required this.vehicleId,
    this.serverVehicleId,
    required this.category,
    this.subCategory,
    required this.productName,
    required this.brand,
    this.specifications = '',
    this.aiDetail = '',
    this.selectionReason = '',
    this.status = ServicePlanStatus.planned,
    this.completedServiceRecordId,
    String? createdAt,
    String? updatedAt,
    this.isSynced = 0,
  })  : createdAt = createdAt ?? DateTime.now().toIso8601String(),
        updatedAt = updatedAt ?? DateTime.now().toIso8601String();

  final int? id;
  final int? serverId;
  final int? localId;
  final int userId;
  final int vehicleId;
  final int? serverVehicleId;
  final String category;
  final String? subCategory;
  final String productName;
  final String brand;
  final String specifications;
  final String aiDetail;
  final String selectionReason;
  final String status;
  final int? completedServiceRecordId;
  final String createdAt;
  final String updatedAt;
  final int isSynced;

  bool get isPlanned => status == ServicePlanStatus.planned;
  bool get isCompleted => status == ServicePlanStatus.completed;
  bool get isCancelled => status == ServicePlanStatus.cancelled;

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      if (serverId != null) 'serverId': serverId,
      'userId': userId,
      'vehicleId': vehicleId,
      if (serverVehicleId != null) 'serverVehicleId': serverVehicleId,
      'category': category,
      'subCategory': subCategory,
      'productName': productName,
      'brand': brand,
      'specifications': specifications,
      'aiDetail': aiDetail,
      'selectionReason': selectionReason,
      'status': status,
      if (completedServiceRecordId != null)
        'completedServiceRecordId': completedServiceRecordId,
      'createdAt': createdAt,
      'updatedAt': updatedAt,
      'isSynced': isSynced,
    };
  }

  Map<String, dynamic> toApiMap({int? resolvedServerVehicleId}) {
    return {
      'user_id': userId,
      'vehicle_id': resolvedServerVehicleId ?? serverVehicleId ?? vehicleId,
      if (id != null) 'local_id': id,
      'category': category,
      if (subCategory != null && subCategory!.trim().isNotEmpty)
        'sub_category': subCategory!.trim(),
      'product_name': productName,
      'brand': brand,
      'specifications': specifications,
      'ai_detail': aiDetail,
      'selection_reason': selectionReason,
    };
  }

  factory ServicePlan.fromMap(Map<String, dynamic> map) {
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

    return ServicePlan(
      id: toNullableInt(map['id']),
      serverId: toNullableInt(map['serverId'] ?? map['server_id']),
      localId: toNullableInt(map['localId'] ?? map['local_id']),
      userId: toInt(map['userId'] ?? map['user_id'], 1),
      vehicleId: toInt(map['vehicleId'] ?? map['vehicle_id'], 0),
      serverVehicleId:
          toNullableInt(map['serverVehicleId'] ?? map['server_vehicle_id']),
      category: map['category']?.toString() ?? '',
      subCategory: (map['subCategory'] ?? map['sub_category'])?.toString(),
      productName:
          (map['productName'] ?? map['product_name'])?.toString() ?? '',
      brand: map['brand']?.toString() ?? '-',
      specifications: map['specifications']?.toString() ?? '',
      aiDetail: (map['aiDetail'] ?? map['ai_detail'])?.toString() ?? '',
      selectionReason:
          (map['selectionReason'] ?? map['selection_reason'])?.toString() ?? '',
      status: map['status']?.toString() ?? ServicePlanStatus.planned,
      completedServiceRecordId: toNullableInt(
        map['completedServiceRecordId'] ?? map['completed_service_record_id'],
      ),
      createdAt: (map['createdAt'] ?? map['created_at'])?.toString(),
      updatedAt: (map['updatedAt'] ?? map['updated_at'])?.toString(),
      isSynced: toInt(map['isSynced'] ?? map['is_synced'], 0),
    );
  }

  ServicePlan copyWith({
    int? id,
    int? serverId,
    int? localId,
    int? userId,
    int? vehicleId,
    int? serverVehicleId,
    String? category,
    String? subCategory,
    String? productName,
    String? brand,
    String? specifications,
    String? aiDetail,
    String? selectionReason,
    String? status,
    int? completedServiceRecordId,
    String? createdAt,
    String? updatedAt,
    int? isSynced,
  }) {
    return ServicePlan(
      id: id ?? this.id,
      serverId: serverId ?? this.serverId,
      localId: localId ?? this.localId,
      userId: userId ?? this.userId,
      vehicleId: vehicleId ?? this.vehicleId,
      serverVehicleId: serverVehicleId ?? this.serverVehicleId,
      category: category ?? this.category,
      subCategory: subCategory ?? this.subCategory,
      productName: productName ?? this.productName,
      brand: brand ?? this.brand,
      specifications: specifications ?? this.specifications,
      aiDetail: aiDetail ?? this.aiDetail,
      selectionReason: selectionReason ?? this.selectionReason,
      status: status ?? this.status,
      completedServiceRecordId:
          completedServiceRecordId ?? this.completedServiceRecordId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isSynced: isSynced ?? this.isSynced,
    );
  }
}
