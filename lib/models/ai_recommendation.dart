import 'dart:convert';

class RecommendationPresetCategory {
  const RecommendationPresetCategory({
    required this.name,
    required this.subOptions,
  });

  final String name;
  final List<String> subOptions;
}

class AiRecommendationPresets {
  static const List<RecommendationPresetCategory> categories = [
    RecommendationPresetCategory(
      name: 'Oli',
      subOptions: [
        'Oli Mesin',
        'Oli Transmisi',
        'Oli Gardan',
        'Minyak Rem / Fluida',
      ],
    ),
    RecommendationPresetCategory(
      name: 'Ban',
      subOptions: [
        'Ban Harian / Touring',
        'Ban Depan',
        'Ban Belakang',
        'Ban Performa / Basah',
      ],
    ),
    RecommendationPresetCategory(
      name: 'Knalpot',
      subOptions: [
        'Knalpot Standar / OEM',
        'Knalpot Slip-On / Harian',
        'Knalpot Full System',
      ],
    ),
    RecommendationPresetCategory(
      name: 'Aki',
      subOptions: [
        'Aki Kering (MF)',
        'Aki Basah',
        'Aki ISS / Start-Stop',
      ],
    ),
    RecommendationPresetCategory(
      name: 'Busi',
      subOptions: [
        'Busi Standar / Nickel',
        'Busi Platinum',
        'Busi Iridium',
      ],
    ),
    RecommendationPresetCategory(
      name: 'Filter Udara',
      subOptions: [
        'Filter Udara Standar / OEM',
        'Filter Udara Reusable / Aftermarket',
      ],
    ),
    RecommendationPresetCategory(
      name: 'Rem',
      subOptions: [
        'Kampas Rem Depan',
        'Kampas Rem Belakang',
        'Minyak Rem',
        'Piringan Cakram',
      ],
    ),
    RecommendationPresetCategory(
      name: 'Komponen Lain',
      subOptions: [
        'Filter Oli / Bensin',
        'Rantai / Gear / V-Belt',
        'Suspensi / Shockbreaker',
        'Lampu / Kelistrikan',
      ],
    ),
  ];

  static const List<String> vehicleTypes = [
    'Mobil MPV / SUV',
    'Mobil Sedan / Hatchback',
    'Mobil Niaga / Pickup',
    'Motor Matic',
    'Motor Bebek / Sport',
    'Kendaraan Listrik / Hybrid',
  ];

  static List<String> subOptionsFor(String category) {
    for (final item in categories) {
      if (item.name == category) return item.subOptions;
    }
    return const [];
  }
}

class VehicleRecommendationItem {
  const VehicleRecommendationItem({
    required this.productName,
    required this.brand,
    required this.specifications,
    required this.vehicleCompatibility,
    required this.pros,
    required this.cons,
    required this.recommendationReason,
    this.uncertaintyNote = '',
  });

  final String productName;
  final String brand;
  final String specifications;
  final String vehicleCompatibility;
  final List<String> pros;
  final List<String> cons;
  final String recommendationReason;
  final String uncertaintyNote;

  factory VehicleRecommendationItem.fromMap(Map<String, dynamic> map) {
    List<String> parseList(dynamic val) {
      if (val is List) {
        return val
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
      final str = val?.toString().trim() ?? '';
      return str.isNotEmpty ? [str] : <String>[];
    }

    return VehicleRecommendationItem(
      productName: map['product_name']?.toString().trim() ?? 'Produk Tanpa Nama',
      brand: map['brand']?.toString().trim() ?? '-',
      specifications: map['specifications']?.toString().trim() ?? '-',
      vehicleCompatibility:
          map['vehicle_compatibility']?.toString().trim() ?? '-',
      pros: parseList(map['pros']),
      cons: parseList(map['cons']),
      recommendationReason:
          map['recommendation_reason']?.toString().trim() ?? '-',
      uncertaintyNote: map['uncertainty_note']?.toString().trim() ?? '',
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'product_name': productName,
      'brand': brand,
      'specifications': specifications,
      'vehicle_compatibility': vehicleCompatibility,
      'pros': pros,
      'cons': cons,
      'recommendation_reason': recommendationReason,
      'uncertainty_note': uncertaintyNote,
    };
  }

  String toReadableDetailJson() => jsonEncode(toMap());
}

class VehicleRecommendationResult {
  const VehicleRecommendationResult({
    required this.summary,
    required this.needsMoreVehicleInfo,
    required this.missingInfoNote,
    required this.items,
    required this.rawReply,
  });

  final String summary;
  final bool needsMoreVehicleInfo;
  final String missingInfoNote;
  final List<VehicleRecommendationItem> items;
  final String rawReply;

  factory VehicleRecommendationResult.fromApiMap(
    Map<String, dynamic> map, {
    String rawReply = '',
  }) {
    final recsRaw = map['recommendations'];
    final items = <VehicleRecommendationItem>[];
    if (recsRaw is List) {
      for (final entry in recsRaw) {
        if (entry is Map) {
          items.add(
            VehicleRecommendationItem.fromMap(
              Map<String, dynamic>.from(entry),
            ),
          );
        }
      }
    }

    return VehicleRecommendationResult(
      summary: map['summary']?.toString().trim() ?? '',
      needsMoreVehicleInfo: map['needs_more_vehicle_info'] == true,
      missingInfoNote: map['missing_info_note']?.toString().trim() ?? '',
      items: items,
      rawReply: rawReply,
    );
  }
}
