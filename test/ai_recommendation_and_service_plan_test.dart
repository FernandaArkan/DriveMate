import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:drivemate/database/database_helper.dart';
import 'package:drivemate/models/ai_recommendation.dart';
import 'package:drivemate/models/service_plan.dart';
import 'package:drivemate/models/service_record.dart';
import 'package:drivemate/models/vehicle.dart';
import 'package:drivemate/pages/add_service_page.dart';
import 'package:drivemate/repositories/vehicle_repository.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('AI Vehicle Recommendation Presets & Parsing', () {
    test('Preset categories match all 8 required categories', () {
      final names = AiRecommendationPresets.categories.map((c) => c.name).toList();
      expect(
        names,
        equals([
          'Oli',
          'Ban',
          'Knalpot',
          'Aki',
          'Busi',
          'Filter Udara',
          'Rem',
          'Komponen Lain',
        ]),
      );
      for (final cat in AiRecommendationPresets.categories) {
        expect(cat.subOptions, isNotEmpty);
      }
    });

    test('VehicleRecommendationResult parses full product details & uncertainty note', () {
      final result = VehicleRecommendationResult.fromApiMap({
        'summary': 'Rekomendasi oli mesin untuk Honda Civic 2022.',
        'needs_more_vehicle_info': true,
        'missing_info_note': 'Kapasitas mesin belum diisi.',
        'recommendations': [
          {
            'product_name': 'Shell Helix Ultra 0W-20',
            'brand': 'Shell',
            'specifications': 'API SP, ILSAC GF-6A, Full Synthetic 0W-20',
            'vehicle_compatibility': 'Cocok untuk mesin bensin modern Honda.',
            'pros': ['Perlindungan aus optimal', 'Efisiensi BBM baik'],
            'cons': ['Harga relatif premium'],
            'recommendation_reason': 'Viskositas sesuai standar pabrikan Honda.',
            'uncertainty_note': 'Pastikan kapasitas liter sesuai buku manual varian mesin Anda.',
          },
        ],
      });

      expect(result.needsMoreVehicleInfo, isTrue);
      expect(result.missingInfoNote, contains('Kapasitas mesin'));
      expect(result.items.length, 1);
      final item = result.items.first;
      expect(item.productName, 'Shell Helix Ultra 0W-20');
      expect(item.brand, 'Shell');
      expect(item.specifications, contains('0W-20'));
      expect(item.vehicleCompatibility, isNotEmpty);
      expect(item.pros, hasLength(2));
      expect(item.cons, hasLength(1));
      expect(item.recommendationReason, isNotEmpty);
      expect(item.uncertaintyNote, isNotEmpty);
    });
  });

  group('Service Plan (Rencana Servis) Lifecycle & User Isolation', () {
    test('Saving service plan starts as Direncanakan and does not enter ServiceRecord or Blockchain', () async {
      SharedPreferences.setMockInitialValues({
        'active_user_id': 101,
        'user_vehicles_101': <String>[],
      });
      final dbHelper = DatabaseHelper.instance;
      final vehId = await dbHelper.insertVehicle(
        Vehicle(
          name: 'Brio RS',
          brand: 'Honda',
          year: 2023,
          plate: 'B 9012 TES',
          mileage: 10000,
          vehicleType: 'Mobil Sedan / Hatchback',
          engineSpec: '1200 cc i-VTEC',
        ),
        userId: 101,
      );

      final beforeRecords = await dbHelper.getServiceRecords(vehicleId: vehId);
      expect(beforeRecords, isEmpty);

      final savedPlan = await dbHelper.addServicePlan(
        ServicePlan(
          userId: 101,
          vehicleId: vehId,
          category: 'Oli',
          subCategory: 'Oli Mesin',
          productName: 'Honda E-Pro Gold 0W-20',
          brand: 'Honda',
          specifications: '0W-20 Full Synthetic',
          selectionReason: 'Sesuai mesin i-VTEC',
        ),
      );

      expect(savedPlan.id, isNotNull);
      expect(savedPlan.status, ServicePlanStatus.planned);
      expect(savedPlan.isPlanned, isTrue);

      // Pastikan belum masuk ke riwayat servis selesai
      final afterPlanRecords = await dbHelper.getServiceRecords(vehicleId: vehId);
      expect(afterPlanRecords, isEmpty);

      // Pastikan terisolasi untuk user 101 dan tidak terlihat oleh user 202
      final plansUser101 = await dbHelper.getServicePlans(
        userId: 101,
        vehicleId: vehId,
        syncRemote: false,
      );
      final plansUser202 = await dbHelper.getServicePlans(
        userId: 202,
        syncRemote: false,
      );
      expect(plansUser101.any((p) => p.id == savedPlan.id), isTrue);
      expect(plansUser202.any((p) => p.id == savedPlan.id), isFalse);
    });

    test('Completing a planned service creates ServiceRecord and maintains blockchain integrity', () async {
      SharedPreferences.setMockInitialValues({
        'active_user_id': 102,
        'user_vehicles_102': <String>[],
      });
      final dbHelper = DatabaseHelper.instance;
      final vehicle = Vehicle(
        name: 'Avanza',
        brand: 'Toyota',
        year: 2022,
        plate: 'D 4567 XYZ',
        mileage: 20000,
      );
      final vehId = await dbHelper.insertVehicle(vehicle, userId: 102);
      final savedVehicle = vehicle.copyWith(id: vehId);

      final plan = await dbHelper.addServicePlan(
        ServicePlan(
          userId: 102,
          vehicleId: vehId,
          category: 'Ban',
          subCategory: 'Ban Harian / Touring',
          productName: 'Bridgestone Ecopia EP150',
          brand: 'Bridgestone',
          specifications: '185/65 R15',
          selectionReason: 'Nyaman untuk harian',
        ),
        vehicle: savedVehicle,
      );

      final completedRecord = await dbHelper.completeServicePlan(
        plan: plan,
        vehicle: savedVehicle,
        title: 'Penggantian Ban: Bridgestone Ecopia EP150',
        date: '26 Nov 2026',
        mileage: 20500,
        cost: 2400000,
        workshop: 'AutoCare Bengkel',
        notes: 'Spooring & balancing sekalian',
      );

      expect(completedRecord.id, isNotNull);
      expect(completedRecord.status, 'Selesai');
      expect(completedRecord.verifyHash(), isTrue);
      expect(completedRecord.prevHash, ServiceRecord.genesisHash);

      final isChainValid = await dbHelper.verifyBlockchainIntegrity(vehicleId: vehId);
      expect(isChainValid, isTrue);

      final updatedPlans = await dbHelper.getServicePlans(
        userId: 102,
        vehicleId: vehId,
        syncRemote: false,
      );
      final updatedPlan = updatedPlans.firstWhere((p) => p.id == plan.id);
      expect(updatedPlan.status, ServicePlanStatus.completed);
      expect(updatedPlan.completedServiceRecordId, completedRecord.id);

      // Tidak bisa diselesaikan dua kali
      expect(
        () => dbHelper.completeServicePlan(
          plan: updatedPlan,
          vehicle: savedVehicle,
          title: 'Duplikat',
          date: '26 Nov 2026',
          mileage: 20500,
          cost: 1000,
          workshop: 'Bengkel',
        ),
        throwsStateError,
      );
    });

    test('Cancelling a service plan keeps it cancelled and out of ServiceRecord', () async {
      SharedPreferences.setMockInitialValues({
        'active_user_id': 103,
        'user_vehicles_103': <String>[],
      });
      final dbHelper = DatabaseHelper.instance;
      final vehicle = Vehicle(
        name: 'Vario 160',
        brand: 'Honda',
        year: 2024,
        plate: 'AB 1111 CC',
        mileage: 4000,
      );
      final vehId = await dbHelper.insertVehicle(vehicle, userId: 103);
      final savedVehicle = vehicle.copyWith(id: vehId);

      final plan = await dbHelper.addServicePlan(
        ServicePlan(
          userId: 103,
          vehicleId: vehId,
          category: 'Busi',
          productName: 'NGK Iridium IX',
          brand: 'NGK',
        ),
        vehicle: savedVehicle,
      );

      final cancelled = await dbHelper.cancelServicePlan(plan);
      expect(cancelled.status, ServicePlanStatus.cancelled);
      expect(cancelled.isCancelled, isTrue);

      final records = await dbHelper.getServiceRecords(vehicleId: vehId);
      expect(records, isEmpty);

      expect(
        () => dbHelper.completeServicePlan(
          plan: cancelled,
          vehicle: savedVehicle,
          title: 'Tidak boleh selesai',
          date: '26 Nov 2026',
          mileage: 4000,
          cost: 0,
          workshop: 'Bengkel',
        ),
        throwsStateError,
      );
    });
  });

  group('AddServicePage Widget Tests', () {
    testWidgets('AddServicePage renders AI Vehicle Recommendation presets and Blockchain tab', (tester) async {
      SharedPreferences.setMockInitialValues({
        'active_user_id': 104,
        'user_vehicles_104': <String>[],
      });
      await tester.runAsync(() async {
        await VehicleRepository.instance.addVehicle(
          Vehicle(
            name: 'Civic RS',
            brand: 'Honda',
            year: 2023,
            plate: 'B 2023 RS',
            mileage: 15000,
            vehicleType: 'Mobil Sedan / Hatchback',
            engineSpec: '1500 cc Turbo',
          ),
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: AddServicePage(
            initialVehicle: VehicleRepository.instance.primaryVehicle,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Tambah Catatan Servis'), findsOneWidget);
      expect(find.text('AI Vehicle Recommendation'), findsOneWidget);
      expect(find.text('Oli'), findsOneWidget);
      expect(find.text('Ban'), findsOneWidget);
      expect(find.text('Knalpot'), findsOneWidget);
      expect(find.text('Aki'), findsOneWidget);
      expect(find.text('Busi'), findsOneWidget);
      expect(find.text('Filter Udara'), findsOneWidget);
      expect(find.text('Rem'), findsOneWidget);
      expect(find.text('Komponen Lain'), findsOneWidget);

      // Pindah ke tab Servis Selesai (Blockchain)
      await tester.tap(find.text('Servis Selesai (Blockchain)'));
      await tester.pumpAndSettle();
      expect(find.text('Catat Servis Aktual (Blockchain)'), findsOneWidget);
    });
  });
}
