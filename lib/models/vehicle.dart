class Vehicle {
  Vehicle({
    this.id,
    this.serverId,
    required this.name,
    required this.brand,
    required this.year,
    required this.plate,
    required this.mileage,
    this.fuelLevel = 65,
    this.status = 'Aktif',
    this.isPrimary = false,
    this.lastServiceDate,
    this.taxDueDate,
    this.vehicleType,
    this.engineSpec,
    this.createdAt,
    this.isSynced = 1,
  });

  final int? id;
  final int? serverId;
  String name;
  String brand;
  int year;
  String plate;
  int mileage;
  int fuelLevel;
  String status;
  bool isPrimary;
  String? lastServiceDate;
  String? taxDueDate;
  String? vehicleType;
  String? engineSpec;
  String? createdAt;
  int isSynced;

  bool get hasCompleteRecommendationSpecs {
    return brand.trim().isNotEmpty &&
        name.trim().isNotEmpty &&
        year > 1885 &&
        (vehicleType != null && vehicleType!.trim().isNotEmpty) &&
        (engineSpec != null && engineSpec!.trim().isNotEmpty);
  }

  // Format data untuk SQLite.
  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'serverId': serverId,
      'name': name,
      'brand': brand,
      'year': year,
      'plate': plate,
      'mileage': mileage,
      'fuelLevel': fuelLevel,
      'status': status,
      'isPrimary': isPrimary ? 1 : 0,
      'lastServiceDate': lastServiceDate,
      'taxDueDate': taxDueDate,
      'vehicleType': vehicleType,
      'engineSpec': engineSpec,
      'createdAt': createdAt ?? DateTime.now().toIso8601String(),
      'isSynced': isSynced,
    };
  }

  // Format data untuk API PostgreSQL.
  Map<String, dynamic> toApiMap({required int userId}) {
    return {
      'user_id': userId,
      'name': name,
      'brand': brand,
      'model': name,
      'plate': plate,
      'year': year,
      'mileage': mileage,
      'fuelLevel': fuelLevel,
      'status': status,
      'isPrimary': isPrimary,
      'lastServiceDate': _toApiDate(lastServiceDate),
      'taxDueDate': _toApiDate(taxDueDate),
      if (vehicleType != null && vehicleType!.trim().isNotEmpty)
        'vehicleType': vehicleType!.trim(),
      if (engineSpec != null && engineSpec!.trim().isNotEmpty)
        'engineSpec': engineSpec!.trim(),
    };
  }

  // Mengubah tanggal tampilan menjadi format YYYY-MM-DD.
  String? _toApiDate(String? value) {
    if (value == null || value.trim().isEmpty) {
      return null;
    }

    final parsed = DateTime.tryParse(value);
    if (parsed != null) {
      final month = parsed.month.toString().padLeft(2, '0');
      final day = parsed.day.toString().padLeft(2, '0');

      return '${parsed.year}-$month-$day';
    }

    return value;
  }

  factory Vehicle.fromMap(Map<String, dynamic> map) {
    int toInt(dynamic value, int fallback) {
      if (value == null) return fallback;
      if (value is int) return value;
      if (value is num) return value.toInt();
      return int.tryParse(value.toString()) ?? fallback;
    }

    bool toBool(dynamic value) {
      if (value is bool) return value;
      if (value is num) return value != 0;

      final text = value?.toString().toLowerCase();
      return text == 'true' || text == '1';
    }

    String? cleanOptional(dynamic val) {
      final str = val?.toString().trim();
      return (str == null || str.isEmpty || str == 'null') ? null : str;
    }

    return Vehicle(
      id: map['id'] == null ? null : toInt(map['id'], 0),
      serverId: map['serverId'] == null ? null : toInt(map['serverId'], 0),
      name: map['name']?.toString() ?? '',
      brand: map['brand']?.toString() ?? '',
      year: toInt(map['year'], DateTime.now().year),
      plate: (map['plate'] ?? map['plate_number'])?.toString() ?? '',
      mileage: toInt(map['mileage'], 0),
      fuelLevel: toInt(map['fuelLevel'] ?? map['fuel_level'], 65),
      status: map['status']?.toString() ?? 'Aktif',
      isPrimary: toBool(map['isPrimary'] ?? map['is_primary']),
      lastServiceDate:
          cleanOptional(map['lastServiceDate'] ?? map['last_service_date']),
      taxDueDate: cleanOptional(map['taxDueDate'] ?? map['tax_due_date']),
      vehicleType: cleanOptional(map['vehicleType'] ?? map['vehicle_type']),
      engineSpec: cleanOptional(map['engineSpec'] ?? map['engine_spec']),
      createdAt: cleanOptional(map['createdAt'] ?? map['created_at']),
      isSynced: toInt(map['isSynced'] ?? map['is_synced'], 1),
    );
  }

  Vehicle copyWith({
    int? id,
    int? serverId,
    String? name,
    String? brand,
    int? year,
    String? plate,
    int? mileage,
    int? fuelLevel,
    String? status,
    bool? isPrimary,
    String? lastServiceDate,
    String? taxDueDate,
    String? vehicleType,
    String? engineSpec,
    String? createdAt,
    int? isSynced,
  }) {
    return Vehicle(
      id: id ?? this.id,
      serverId: serverId ?? this.serverId,
      name: name ?? this.name,
      brand: brand ?? this.brand,
      year: year ?? this.year,
      plate: plate ?? this.plate,
      mileage: mileage ?? this.mileage,
      fuelLevel: fuelLevel ?? this.fuelLevel,
      status: status ?? this.status,
      isPrimary: isPrimary ?? this.isPrimary,
      lastServiceDate: lastServiceDate ?? this.lastServiceDate,
      taxDueDate: taxDueDate ?? this.taxDueDate,
      vehicleType: vehicleType ?? this.vehicleType,
      engineSpec: engineSpec ?? this.engineSpec,
      createdAt: createdAt ?? this.createdAt,
      isSynced: isSynced ?? this.isSynced,
    );
  }
}
