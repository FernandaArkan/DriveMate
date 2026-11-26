import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/reminder_item.dart';
import '../models/service_plan.dart';
import '../models/service_record.dart';
import '../models/trip_record.dart';
import '../models/user_profile.dart';
import '../models/vehicle.dart';
import 'platform_init.dart';
import '../services/api_service.dart';


class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;
  static WebDatabaseAdapter? _webDatabase;

  DatabaseHelper._init();

  Future<dynamic> get database async {
    if (kIsWeb) {
      if (_webDatabase != null) return _webDatabase!;
      _webDatabase = WebDatabaseAdapter();
      await _webDatabase!.init();
      return _webDatabase!;
    }

    if (_database != null) return _database!;
    _database = await _initDB('drivemate.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    initPlatformDatabase();

    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 3,
      onCreate: _createDB,
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _addColumnIfMissing(db, 'vehicles', 'serverId', 'INTEGER');
        }
        if (oldVersion < 3) {
          await _migrateToV3(db);
        }
      },
      onOpen: (db) async {
        await _migrateToV3(db);
      },
    );
  }

  Future<void> _addColumnIfMissing(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    final exists = cols.any(
      (c) => (c['name']?.toString() ?? '').toLowerCase() == column.toLowerCase(),
    );
    if (!exists) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    }
  }

  Future<void> _migrateToV3(Database db) async {
    await _addColumnIfMissing(db, 'vehicles', 'serverId', 'INTEGER');
    await _addColumnIfMissing(db, 'vehicles', 'vehicleType', 'TEXT');
    await _addColumnIfMissing(db, 'vehicles', 'engineSpec', 'TEXT');

    await _addColumnIfMissing(db, 'service_records', 'serverId', 'INTEGER');
    await _addColumnIfMissing(db, 'service_records', 'userId', 'INTEGER');
    await _addColumnIfMissing(db, 'service_records', 'localVehicleId', 'INTEGER');
    await _addColumnIfMissing(
        db, 'service_records', 'isSynced', 'INTEGER NOT NULL DEFAULT 0');
    await _addColumnIfMissing(
        db, 'service_records', 'servicePlanId', 'INTEGER');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS service_plans (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        serverId INTEGER,
        userId INTEGER NOT NULL,
        vehicleId INTEGER NOT NULL,
        serverVehicleId INTEGER,
        category TEXT NOT NULL,
        subCategory TEXT,
        productName TEXT NOT NULL,
        brand TEXT NOT NULL,
        specifications TEXT,
        aiDetail TEXT,
        selectionReason TEXT,
        status TEXT NOT NULL DEFAULT 'Direncanakan',
        completedServiceRecordId INTEGER,
        createdAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL,
        isSynced INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE vehicles (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        brand TEXT NOT NULL,
        year INTEGER NOT NULL,
        plate TEXT NOT NULL,
        mileage INTEGER NOT NULL,
        fuelLevel INTEGER NOT NULL DEFAULT 65,
        status TEXT NOT NULL DEFAULT 'Aktif',
        isPrimary INTEGER NOT NULL DEFAULT 0,
        lastServiceDate TEXT,
        taxDueDate TEXT,
        vehicleType TEXT,
        engineSpec TEXT,
        createdAt TEXT NOT NULL,
        serverId INTEGER,
        isSynced INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE service_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        serverId INTEGER,
        userId INTEGER,
        vehicleId INTEGER NOT NULL,
        localVehicleId INTEGER,
        title TEXT NOT NULL,
        serviceType TEXT NOT NULL,
        date TEXT NOT NULL,
        mileage INTEGER NOT NULL,
        workshop TEXT NOT NULL,
        cost INTEGER NOT NULL DEFAULT 0,
        notes TEXT,
        status TEXT NOT NULL DEFAULT 'Selesai',
        prevHash TEXT NOT NULL,
        hash TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        isSynced INTEGER NOT NULL DEFAULT 0,
        servicePlanId INTEGER
      )
    ''');

    await db.execute('''
      CREATE TABLE service_plans (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        serverId INTEGER,
        userId INTEGER NOT NULL,
        vehicleId INTEGER NOT NULL,
        serverVehicleId INTEGER,
        category TEXT NOT NULL,
        subCategory TEXT,
        productName TEXT NOT NULL,
        brand TEXT NOT NULL,
        specifications TEXT,
        aiDetail TEXT,
        selectionReason TEXT,
        status TEXT NOT NULL DEFAULT 'Direncanakan',
        completedServiceRecordId INTEGER,
        createdAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL,
        isSynced INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE reminders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        vehicleId INTEGER,
        title TEXT NOT NULL,
        message TEXT NOT NULL,
        category TEXT NOT NULL,
        timeAgo TEXT NOT NULL,
        targetDate TEXT,
        targetMileage INTEGER,
        isRead INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE trips (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        destination TEXT NOT NULL,
        distanceKm REAL NOT NULL,
        durationMinutes INTEGER NOT NULL,
        date TEXT NOT NULL,
        startLocation TEXT NOT NULL,
        notes TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE user_profile (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        email TEXT NOT NULL,
        phone TEXT NOT NULL,
        avatarUrl TEXT,
        isBiometricEnabled INTEGER NOT NULL DEFAULT 0,
        token TEXT,
        passwordHash TEXT
      )
    ''');

    await _seedInitialData(db);
  }

  Future<void> _seedInitialData(Database db) async {
    final civicId = await db.insert('vehicles', {
      'name': 'Civic',
      'brand': 'Honda',
      'year': 2022,
      'plate': 'B 1234 KZ',
      'mileage': 12450,
      'fuelLevel': 65,
      'status': 'Dalam kondisi baik',
      'isPrimary': 1,
      'lastServiceDate': '10 Mar 2025',
      'taxDueDate': '12 Jul 2026',
      'createdAt': DateTime.now().toIso8601String(),
      'isSynced': 1,
    });

    await db.insert('vehicles', {
      'name': 'NMAX',
      'brand': 'Yamaha',
      'year': 2023,
      'plate': 'AB 5678 CD',
      'mileage': 8200,
      'fuelLevel': 80,
      'status': 'Dalam kondisi baik',
      'isPrimary': 0,
      'lastServiceDate': '05 Jan 2025',
      'taxDueDate': '20 Nov 2026',
      'createdAt': DateTime.now().toIso8601String(),
      'isSynced': 1,
    });

    var prevHash =
        '0000000000000000000000000000000000000000000000000000000000000000';

    final rec1 = ServiceRecord(
      vehicleId: civicId,
      title: 'Pemeriksaan Rem',
      serviceType: 'Pemeriksaan',
      date: '12 Mei 2024',
      mileage: 6000,
      workshop: 'Honda Workshop',
      cost: 350000,
      notes: 'Pemeriksaan berkala kampas rem depan dan belakang.',
      status: 'Selesai',
      prevHash: prevHash,
      timestamp: '2024-05-12T10:00:00',
    );
    await db.insert('service_records', rec1.toMap());
    prevHash = rec1.hash;

    final rec2 = ServiceRecord(
      vehicleId: civicId,
      title: 'Ganti Filter Udara',
      serviceType: 'Penggantian',
      date: '23 Agu 2024',
      mileage: 8000,
      workshop: 'AutoCare Bengkel',
      cost: 200000,
      notes: 'Penggantian filter udara original OEM Honda.',
      status: 'Selesai',
      prevHash: prevHash,
      timestamp: '2024-08-23T14:30:00',
    );
    await db.insert('service_records', rec2.toMap());
    prevHash = rec2.hash;

    final rec3 = ServiceRecord(
      vehicleId: civicId,
      title: 'Servis Berkala',
      serviceType: 'Servis',
      date: '15 Nov 2024',
      mileage: 10000,
      workshop: 'Honda Workshop',
      cost: 1200000,
      notes: 'Servis 10.000 km komplit: tune up, rotasi ban, cek fluida.',
      status: 'Selesai',
      prevHash: prevHash,
      timestamp: '2024-11-15T09:15:00',
    );
    await db.insert('service_records', rec3.toMap());
    prevHash = rec3.hash;

    final rec4 = ServiceRecord(
      vehicleId: civicId,
      title: 'Ganti Oli Mesin',
      serviceType: 'Servis',
      date: '10 Mar 2025',
      mileage: 12000,
      workshop: 'AutoCare Bengkel',
      cost: 650000,
      notes: 'Ganti oli Fully Synthetic 0W-20 & filter oli.',
      status: 'Selesai',
      prevHash: prevHash,
      timestamp: '2025-03-10T11:00:00',
    );
    await db.insert('service_records', rec4.toMap());

    await db.insert('reminders', {
      'vehicleId': civicId,
      'title': 'Pengingat Servis',
      'message': 'Servis berkala sudah mendekati. Dalam 2.500 km lagi.',
      'category': 'Servis',
      'timeAgo': '2 jam lalu',
      'targetMileage': 15000,
      'isRead': 0,
    });

    await db.insert('reminders', {
      'vehicleId': civicId,
      'title': 'Pajak Kendaraan',
      'message': 'Pajak kendaraan Anda akan jatuh tempo pada 12 Jul 2026.',
      'category': 'Pajak',
      'timeAgo': '5 jam lalu',
      'targetDate': '12 Jul 2026',
      'isRead': 0,
    });

    await db.insert('reminders', {
      'vehicleId': civicId,
      'title': 'Cuaca Buruk',
      'message': 'Diperkirakan hujan di lokasi Anda pada 1 jam ke depan.',
      'category': 'Sistem',
      'timeAgo': '8 jam lalu',
      'isRead': 0,
    });

    await db.insert('reminders', {
      'vehicleId': civicId,
      'title': 'Pembaruan Aplikasi',
      'message': 'Versi terbaru tersedia. Fitur lebih lengkap dan stabil.',
      'category': 'Sistem',
      'timeAgo': '1 hari lalu',
      'isRead': 1,
    });

    await db.insert('user_profile', {
      'id': 1,
      'name': 'Andi Pratama',
      'email': 'andi@email.com',
      'phone': '081234567890',
      'avatarUrl': null,
      'isBiometricEnabled': 0,
      'token': 'drivemate_jwt_token_sample_123',
      'passwordHash': '123456',
    });

    await db.insert('trips', {
      'destination': 'Bengkel AutoCare',
      'distanceKm': 2.4,
      'durationMinutes': 8,
      'date': '2026-10-20',
      'startLocation': 'Lokasi Anda',
      'notes': 'Perjalanan menuju bengkel servis terdekat',
    });
  }

    // === VEHICLE CRUD & SYNC ===

  // Mengambil kendaraan dari database lokal dan menyinkronkan dengan backend API jika online.
  Future<List<Vehicle>> getVehicles({int? userId}) async {
    final db = await database;
    final prefs = await SharedPreferences.getInstance();
    final activeId = prefs.getInt('active_user_id');
    final currentUserId = userId ?? activeId ?? 1;

    // Bersihkan data dummy Yamaha NMAX warisan jika masih tersisa di database
    try {
      await db.delete(
        'vehicles',
        where: 'LOWER(name) LIKE ? OR LOWER(brand) LIKE ?',
        whereArgs: ['%nmax%', '%nmax%'],
      );
    } catch (_) {}

    final userVehiclesKey = 'user_vehicles_$currentUserId';
    List<String>? userVehicleIds = prefs.getStringList(userVehiclesKey);

    if (userVehicleIds == null) {
      userVehicleIds = [];
      await prefs.setStringList(userVehiclesKey, userVehicleIds);
    }

    // Sinkronisasi dengan backend API berdasarkan currentUserId yang aktif
    try {
      final remoteList = await ApiService.instance.getVehicles(userId: currentUserId);
      if (remoteList.isNotEmpty) {
        final existingUserVehicles = userVehicleIds.isEmpty
            ? <Map<String, dynamic>>[]
            : List<Map<String, dynamic>>.from(
                await db.query(
                  'vehicles',
                  where: 'id IN (${userVehicleIds.map((_) => '?').join(',')})',
                  whereArgs: userVehicleIds.map(int.parse).toList(),
                ) as List,
              );

        for (final rv in remoteList) {
          if (rv.name.toLowerCase().contains('nmax') ||
              rv.brand.toLowerCase().contains('nmax') ||
              rv.id == null) {
            continue;
          }

          final remoteServerId = rv.serverId ?? rv.id!;
          Map<String, dynamic>? matchedRow;
          for (final row in existingUserVehicles) {
            final rowServerId = int.tryParse(row['serverId']?.toString() ?? '');
            final rowId = int.tryParse(row['id']?.toString() ?? '');
            if (rowServerId == remoteServerId ||
                (rowServerId == null && rowId == remoteServerId)) {
              matchedRow = row;
              break;
            }
          }

          if (matchedRow != null) {
            final localId = int.parse(matchedRow['id'].toString());
            final merged = rv
                .copyWith(
                  id: localId,
                  serverId: remoteServerId,
                  vehicleType: rv.vehicleType ??
                      matchedRow['vehicleType']?.toString(),
                  engineSpec:
                      rv.engineSpec ?? matchedRow['engineSpec']?.toString(),
                  isSynced: 1,
                )
                .toMap();
            await db.update('vehicles', merged, where: 'id = ?', whereArgs: [localId]);
            if (!userVehicleIds.contains(localId.toString())) {
              userVehicleIds.add(localId.toString());
            }
          } else {
            final idTaken = await db.query(
              'vehicles',
              where: 'id = ?',
              whereArgs: [remoteServerId],
              limit: 1,
            );
            final insertMap = rv
                .copyWith(
                  serverId: remoteServerId,
                  isSynced: 1,
                )
                .toMap();
            if ((idTaken as List).isNotEmpty) {
              insertMap.remove('id');
            }
            final insertedLocalId = await db.insert('vehicles', insertMap) as int;
            if (!userVehicleIds.contains(insertedLocalId.toString())) {
              userVehicleIds.add(insertedLocalId.toString());
            }
          }
        }
        await prefs.setStringList(userVehiclesKey, userVehicleIds);
      }
    } catch (_) {
      // Mode offline: gunakan data lokal
    }

    if (userVehicleIds.isEmpty) {
      return [];
    }

    final localMaps = await db.query(
      'vehicles',
      where: 'id IN (${userVehicleIds.map((_) => '?').join(',')})',
      whereArgs: userVehicleIds.map(int.parse).toList(),
      orderBy: 'isPrimary DESC, id ASC',
    );

    List<Vehicle> list = (localMaps as List)
        .map((m) => Vehicle.fromMap(Map<String, dynamic>.from(m)))
        .where((v) => !v.name.toLowerCase().contains('nmax') && !v.brand.toLowerCase().contains('nmax'))
        .toList();

    list.sort((a, b) {
      if (a.isPrimary != b.isPrimary) {
        return a.isPrimary ? -1 : 1;
      }
      return (a.id ?? 0).compareTo(b.id ?? 0);
    });

    return list;
  }

  // Mengambil kendaraan utama
  Future<Vehicle?> getPrimaryVehicle({int? userId}) async {
    final vehicles = await getVehicles(userId: userId);
    if (vehicles.isEmpty) return null;
    for (final vehicle in vehicles) {
      if (vehicle.isPrimary) return vehicle;
    }
    return vehicles.first;
  }

  // Menambahkan kendaraan secara offline-first dan sync ke backend jika online
  Future<int> insertVehicle(Vehicle vehicle, {int? userId}) async {
    final db = await database;
    final prefs = await SharedPreferences.getInstance();
    final currentUserId = userId ?? prefs.getInt('active_user_id') ?? 1;

    final userVehiclesKey = 'user_vehicles_$currentUserId';
    final userVehicleIds = prefs.getStringList(userVehiclesKey) ?? [];

    final isFirst = userVehicleIds.isEmpty;
    if (isFirst) {
      vehicle.isPrimary = true;
    }

    // Jika kendaraan baru menjadi kendaraan utama,
    // hapus status utama dari kendaraan milik pengguna ini.
    if (vehicle.isPrimary && userVehicleIds.isNotEmpty) {
      await db.update(
        'vehicles',
        {'isPrimary': 0},
        where: 'id IN (${userVehicleIds.map((_) => '?').join(',')})',
        whereArgs: userVehicleIds.map(int.parse).toList(),
      );
    }

    // Simpan kendaraan ke database lokal terlebih dahulu.
    final localMap = vehicle.toMap();
    localMap['isSynced'] = 0;
    if (isFirst) {
      localMap['isPrimary'] = 1;
    }

    // ID ini adalah ID lokal SQLite, bukan ID server.
    final localId = await db.insert('vehicles', localMap);

    // Simpan ID lokal ke daftar kendaraan pengguna.
    if (!userVehicleIds.contains(localId.toString())) {
      userVehicleIds.add(localId.toString());
      await prefs.setStringList(userVehiclesKey, userVehicleIds);
    }

    // Coba sinkronkan kendaraan ke backend.
    try {
      final remoteVehicle = await ApiService.instance.addVehicle(
        vehicle: vehicle,
        userId: currentUserId,
      );

      // Simpan ID server tanpa mengubah ID lokal.
      if (remoteVehicle.id != null) {
        await db.update(
          'vehicles',
          {
            'serverId': remoteVehicle.id,
            'isSynced': 1,
          },
          where: 'id = ?',
          whereArgs: [localId],
        );
      }
    } catch (e) {
      // Jika gagal terhubung, kendaraan tetap tersimpan secara lokal.
      debugPrint('insertVehicle disimpan lokal (offline): $e');
    }

    return localId;
  }


Future<int> updateVehicle(Vehicle vehicle, {int? userId}) async {
  final db = await database;
  final prefs = await SharedPreferences.getInstance();
  final currentUserId = userId ?? prefs.getInt('active_user_id') ?? 1;

  if (vehicle.id == null) {
    throw ArgumentError('ID lokal kendaraan tidak boleh kosong.');
  }

  final userVehiclesKey = 'user_vehicles_$currentUserId';
  final userVehicleIds = prefs.getStringList(userVehiclesKey) ?? [];

  if (vehicle.isPrimary && userVehicleIds.isNotEmpty) {
    await db.update(
      'vehicles',
      {'isPrimary': 0},
      where: 'id IN (${userVehicleIds.map((_) => '?').join(',')}) AND id != ?',
      whereArgs: [...userVehicleIds.map(int.parse), vehicle.id],
    );
  }

  // Simpan perubahan menggunakan ID lokal SQLite.
  final localMap = vehicle.toMap();
  localMap['isSynced'] = 0;

  await db.update(
    'vehicles',
    localMap,
    where: 'id = ?',
    whereArgs: [vehicle.id],
  );

  // Jika tidak memiliki ID server, biarkan menunggu sinkronisasi.
  if (vehicle.serverId == null) {
    return vehicle.id!;
  }

  // Kirim perubahan ke backend menggunakan ID server.
  try {
    final updatedVehicle = await ApiService.instance.updateVehicle(
      vehicle: vehicle,
      userId: currentUserId,
    );

    if (updatedVehicle != null) {
      await db.update(
        'vehicles',
        {
          'serverId': updatedVehicle.id ?? vehicle.serverId,
          'isSynced': 1,
        },
        where: 'id = ?',
        whereArgs: [vehicle.id],
      );
    }
  } catch (e) {
    debugPrint('updateVehicle tersimpan lokal; sinkronisasi tertunda: $e');
  }

  return vehicle.id!;
}



  // Menghapus data kendaraan lokal dan server
  Future<int> deleteVehicle(int id, {int? userId}) async {
    final db = await database;
    final prefs = await SharedPreferences.getInstance();
    final currentUserId = userId ?? prefs.getInt('active_user_id') ?? 1;

    // Ambil data kendaraan sebelum dihapus untuk mendapatkan serverId.
    final vehicleRows = await db.query(
      'vehicles',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );

    if (vehicleRows.isEmpty) {
      return 0;
    }

    final vehicleData = Map<String, dynamic>.from(vehicleRows.first);
    final serverId = vehicleData['serverId'] == null
        ? null
        : int.tryParse(vehicleData['serverId'].toString());

    // Hapus data berdasarkan ID lokal SQLite.
    final deleted = await db.delete(
      'vehicles',
      where: 'id = ?',
      whereArgs: [id],
    );

    // Hapus ID lokal dari daftar kendaraan pengguna.
    final userVehiclesKey = 'user_vehicles_$currentUserId';
    final userVehicleIds = prefs.getStringList(userVehiclesKey);

    if (userVehicleIds != null) {
      userVehicleIds.remove(id.toString());
      await prefs.setStringList(userVehiclesKey, userVehicleIds);
    }

    // Jika masih ada kendaraan tetapi tidak ada yang utama,
    // jadikan kendaraan pertama sebagai kendaraan utama.
    final remaining = await getVehicles(userId: currentUserId);

    if (remaining.isNotEmpty &&
        !remaining.any((vehicle) => vehicle.isPrimary)) {
      await setPrimaryVehicle(
        remaining.first.id!,
        userId: currentUserId,
      );
    }

    // Hapus kendaraan di server menggunakan ID server.
    if (serverId != null) {
      try {
        await ApiService.instance.deleteVehicle(
          id: serverId,
          userId: currentUserId,
        );
      } catch (e) {
        debugPrint(
          'Kendaraan dihapus lokal, tetapi penghapusan server gagal: $e',
        );
      }
    }

    return deleted;
  }

  // Mengatur kendaraan utama
  Future<void> setPrimaryVehicle(int id, {int? userId}) async {
    final db = await database;
    final prefs = await SharedPreferences.getInstance();
    final currentUserId = userId ?? prefs.getInt('active_user_id') ?? 1;

    final userVehiclesKey = 'user_vehicles_$currentUserId';
    final userVehicleIds = prefs.getStringList(userVehiclesKey) ?? [id.toString()];

    if (userVehicleIds.isNotEmpty) {
      await db.update(
        'vehicles',
        {'isPrimary': 0},
        where: 'id IN (${userVehicleIds.map((_) => '?').join(',')})',
        whereArgs: userVehicleIds.map(int.parse).toList(),
      );
    }
    await db.update(
      'vehicles',
      {'isPrimary': 1},
      where: 'id = ?',
      whereArgs: [id],
    );

    try {
      final v = (await db.query('vehicles', where: 'id = ?', whereArgs: [id], limit: 1)) as List;
      if (v.isNotEmpty) {
        final vehicle = Vehicle.fromMap(Map<String, dynamic>.from(v.first));
        await ApiService.instance.updateVehicle(vehicle: vehicle, userId: currentUserId);
      }
    } catch (_) {}
  }


  // Sinkronisasi kendaraan lokal yang tertunda ke PostgreSQL backend
  Future<int> syncPendingVehicles({int? userId}) async {
    final db = await database;
    final prefs = await SharedPreferences.getInstance();
    final currentUserId = userId ?? prefs.getInt('active_user_id') ?? 1;

    final unsynced = await db.query(
      'vehicles',
      where: 'isSynced = ?',
      whereArgs: [0],
    );

    if (unsynced.isEmpty) return 0;

    int syncedCount = 0;

    for (final row in unsynced) {
      final map = Map<String, dynamic>.from(row);
      final vehicle = Vehicle.fromMap(map);

      try {
        // Kendaraan yang belum memiliki ID server perlu dibuat di server.
        if (vehicle.serverId == null) {
          final remoteVehicle = await ApiService.instance.addVehicle(
            vehicle: vehicle,
            userId: currentUserId,
          );

          if (remoteVehicle.id != null) {
            await db.update(
              'vehicles',
              {
                'serverId': remoteVehicle.id,
                'isSynced': 1,
              },
              where: 'id = ?',
              whereArgs: [vehicle.id],
            );

            syncedCount++;
          }
        } else {
          // Kendaraan yang sudah memiliki ID server diperbarui.
          final updatedVehicle = await ApiService.instance.updateVehicle(
            vehicle: vehicle,
            userId: currentUserId,
          );

          if (updatedVehicle != null) {
            await db.update(
              'vehicles',
              {
                'isSynced': 1,
              },
              where: 'id = ?',
              whereArgs: [vehicle.id],
            );

            syncedCount++;
          }
        }
      } catch (e) {
        debugPrint(
          'Sinkronisasi kendaraan lokal ${vehicle.id} gagal: $e',
        );
      }
    }

    return syncedCount;
  }


  // === SERVICE RECORDS CRUD & BLOCKCHAIN ===
  Future<List<ServiceRecord>> getServiceRecords({
    int? vehicleId,
    int? serverVehicleId,
    int? userId,
    bool syncRemote = false,
  }) async {
    final db = await database;

    if (syncRemote && vehicleId != null && userId != null) {
      await _pullRemoteServiceRecords(
        db: db,
        localVehicleId: vehicleId,
        serverVehicleId: serverVehicleId,
        userId: userId,
      );
    }

    final maps = vehicleId != null
        ? await db.query('service_records', where: 'vehicleId = ?', whereArgs: [vehicleId], orderBy: 'id DESC')
        : await db.query('service_records', orderBy: 'id DESC');
    return (maps as List).map((m) => ServiceRecord.fromMap(Map<String, dynamic>.from(m))).toList();
  }

  Future<void> _pullRemoteServiceRecords({
    required dynamic db,
    required int localVehicleId,
    int? serverVehicleId,
    required int userId,
  }) async {
    try {
      int? resolvedServerVid = serverVehicleId;
      if (resolvedServerVid == null || resolvedServerVid < 1) {
        final vehRows = await db.query(
          'vehicles',
          where: 'id = ?',
          whereArgs: [localVehicleId],
          limit: 1,
        ) as List;
        if (vehRows.isNotEmpty) {
          resolvedServerVid = int.tryParse(
            vehRows.first['serverId']?.toString() ?? '',
          );
        }
      }
      if (resolvedServerVid == null || resolvedServerVid < 1) return;

      final remoteRecords = await ApiService.instance.getServiceRecords(
        userId: userId,
        serverVehicleId: resolvedServerVid,
      );
      if (remoteRecords.isEmpty) return;

      // Urutkan menaik berdasarkan serverId agar urutan insert SQLite sesuai urutan kronologis rantai hash.
      remoteRecords.sort(
        (a, b) => (a.serverId ?? 0).compareTo(b.serverId ?? 0),
      );

      final localRows = List<Map<String, dynamic>>.from(
        await db.query(
          'service_records',
          where: 'vehicleId = ?',
          whereArgs: [localVehicleId],
        ) as List,
      );

      for (final rr in remoteRecords) {
        Map<String, dynamic>? matched;
        for (final lr in localRows) {
          final lServerId = int.tryParse(lr['serverId']?.toString() ?? '');
          final lHash = lr['hash']?.toString() ?? '';
          if ((rr.serverId != null && lServerId == rr.serverId) ||
              (rr.hash.isNotEmpty && lHash == rr.hash)) {
            matched = lr;
            break;
          }
        }
        final matchedPlanId = rr.servicePlanId ??
            int.tryParse(matched?['servicePlanId']?.toString() ?? '');
        final localRecMap = rr
            .copyWith(
              id: matched != null ? int.tryParse(matched['id']?.toString() ?? '') : null,
              vehicleId: localVehicleId,
              userId: userId,
              isSynced: 1,
              servicePlanId: matchedPlanId,
            )
            .toMap();

        if (matched != null) {
          await db.update(
            'service_records',
            localRecMap,
            where: 'id = ?',
            whereArgs: [matched['id']],
          );
        } else {
          localRecMap.remove('id');
          await db.insert('service_records', localRecMap);
        }
      }
    } catch (e) {
      debugPrint('Pull remote service records dilewati (offline): $e');
    }
  }

  Future<int> addServiceRecord(
    ServiceRecord record, {
    Vehicle? vehicle,
    int? userId,
  }) async {
    final db = await database;
    final prefs = await SharedPreferences.getInstance();
    final currentUserId = userId ?? prefs.getInt('active_user_id') ?? 1;

    final map = record
        .copyWith(
          userId: record.userId ?? currentUserId,
          isSynced: 0,
        )
        .toMap();
    final localId = await db.insert('service_records', map) as int;

    if (vehicle != null && record.isCompleted) {
      try {
        final saved = record.copyWith(
          id: localId,
          userId: currentUserId,
        );
        await ensureServiceRecordSynced(
          saved,
          vehicle: vehicle,
          userId: currentUserId,
        );
      } catch (e) {
        debugPrint('addServiceRecord disimpan lokal (offline): $e');
      }
    }

    return localId;
  }

  Future<int> ensureVehicleServerId(
    Vehicle vehicle, {
    required int userId,
    bool forceRefresh = false,
  }) async {
    final db = await database;
    if (!forceRefresh && vehicle.serverId != null && vehicle.serverId! > 0) {
      return vehicle.serverId!;
    }

    if (!forceRefresh && vehicle.id != null) {
      final rows = await db.query(
        'vehicles',
        where: 'id = ?',
        whereArgs: [vehicle.id],
        limit: 1,
      ) as List;
      if (rows.isNotEmpty) {
        final dbServerId = int.tryParse(rows.first['serverId']?.toString() ?? '');
        if (dbServerId != null && dbServerId > 0) {
          return dbServerId;
        }
      }
    }

    // Coba cocokkan dari daftar kendaraan di server berdasarkan plat nomor atau nama
    final remoteVehicles = await ApiService.instance.getVehicles(userId: userId);
    for (final rv in remoteVehicles) {
      final samePlate = rv.plate.trim().toLowerCase() ==
          vehicle.plate.trim().toLowerCase();
      final sameName = rv.name.trim().toLowerCase() ==
              vehicle.name.trim().toLowerCase() &&
          rv.brand.trim().toLowerCase() == vehicle.brand.trim().toLowerCase();
      if ((samePlate && vehicle.plate.trim().isNotEmpty) || sameName) {
        final sid = rv.serverId ?? rv.id;
        if (sid != null && sid > 0) {
          if (vehicle.id != null) {
            await db.update(
              'vehicles',
              {'serverId': sid, 'isSynced': 1},
              where: 'id = ?',
              whereArgs: [vehicle.id],
            );
          }
          return sid;
        }
      }
    }

    // Jika belum ada di server, daftarkan kendaraan ke PostgreSQL terlebih dahulu
    final created = await ApiService.instance.addVehicle(
      vehicle: vehicle,
      userId: userId,
    );
    final createdSid = created.serverId ?? created.id;
    if (createdSid == null || createdSid < 1) {
      throw Exception('Gagal mendapatkan serverId kendaraan.');
    }
    if (vehicle.id != null) {
      await db.update(
        'vehicles',
        {'serverId': createdSid, 'isSynced': 1},
        where: 'id = ?',
        whereArgs: [vehicle.id],
      );
    }
    return createdSid;
  }

  Future<ServiceRecord> ensureServiceRecordSynced(
    ServiceRecord record, {
    required Vehicle vehicle,
    required int userId,
    bool forceResync = false,
  }) async {
    if (!record.isCompleted) {
      throw StateError(
        'Hanya catatan servis berstatus Selesai yang dapat disinkronkan ke Blockchain.',
      );
    }

    final db = await database;
    var serverVehicleId = await ensureVehicleServerId(
      vehicle,
      userId: userId,
    );

    if (!forceResync && record.serverId != null && record.serverId! > 0) {
      return record;
    }

    if (!forceResync && record.id != null) {
      final rows = await db.query(
        'service_records',
        where: 'id = ?',
        whereArgs: [record.id],
        limit: 1,
      ) as List;
      if (rows.isNotEmpty) {
        final existingSid =
            int.tryParse(rows.first['serverId']?.toString() ?? '');
        if (existingSid != null && existingSid > 0) {
          return record.copyWith(
            serverId: existingSid,
            userId: userId,
            isSynced: 1,
          );
        }
      }
    }

    ServiceRecord synced;
    try {
      synced = await ApiService.instance.createServiceRecord(
        record: record,
        userId: userId,
        serverVehicleId: serverVehicleId,
      );
    } catch (e) {
      if (e.toString().contains('Kendaraan tidak ditemukan')) {
        serverVehicleId = await ensureVehicleServerId(
          vehicle,
          userId: userId,
          forceRefresh: true,
        );
        synced = await ApiService.instance.createServiceRecord(
          record: record,
          userId: userId,
          serverVehicleId: serverVehicleId,
        );
      } else {
        rethrow;
      }
    }

    if (record.id != null && synced.serverId != null) {
      await db.update(
        'service_records',
        {
          'serverId': synced.serverId,
          'userId': userId,
          'isSynced': 1,
        },
        where: 'id = ?',
        whereArgs: [record.id],
      );
    }

    return synced;
  }

  Future<int> syncPendingServiceRecords({int? userId}) async {
    final db = await database;
    final prefs = await SharedPreferences.getInstance();
    final currentUserId = userId ?? prefs.getInt('active_user_id') ?? 1;

    final allLocal = List<Map<String, dynamic>>.from(
      await db.query('service_records') as List,
    );
    int syncedCount = 0;

    for (final row in allLocal) {
      final rec = ServiceRecord.fromMap(row);
      if (!rec.isCompleted) continue;
      if (rec.isSynced == 1 && rec.serverId != null && rec.serverId! > 0) {
        continue;
      }

      final vehRows = await db.query(
        'vehicles',
        where: 'id = ?',
        whereArgs: [rec.vehicleId],
        limit: 1,
      ) as List;
      if (vehRows.isEmpty) continue;
      final vehicle = Vehicle.fromMap(Map<String, dynamic>.from(vehRows.first));

      try {
        await ensureServiceRecordSynced(
          rec,
          vehicle: vehicle,
          userId: rec.userId ?? currentUserId,
        );
        syncedCount++;
      } catch (e) {
        debugPrint('Sync service_record ${rec.id} tertunda: $e');
      }
    }
    return syncedCount;
  }

  Future<bool> verifyBlockchainIntegrity({int? vehicleId}) async {
    final db = await database;
    if (vehicleId != null) {
      return _verifyChainForVehicle(db, vehicleId);
    }

    // Jika vehicleId tidak ditentukan, verifikasi seluruh rantai kendaraan secara independen
    final allRecords = await db.query('service_records');
    if ((allRecords as List).isEmpty) return true;

    final vehicleIds = <int>{};
    for (final r in allRecords) {
      final vId = r['vehicleId'] as int?;
      if (vId != null) vehicleIds.add(vId);
    }

    for (final vId in vehicleIds) {
      final isValid = await _verifyChainForVehicle(db, vId);
      if (!isValid) return false;
    }
    return true;
  }

  Future<bool> _verifyChainForVehicle(dynamic db, int vehicleId) async {
    final maps = await db.query(
      'service_records',
      where: 'vehicleId = ?',
      whereArgs: [vehicleId],
      orderBy: 'id ASC',
    );

    if ((maps as List).isEmpty) return true;

    int? serverVehicleId;
    try {
      final vehRows = await db.query(
        'vehicles',
        where: 'id = ?',
        whereArgs: [vehicleId],
        limit: 1,
      ) as List;
      if (vehRows.isNotEmpty) {
        serverVehicleId =
            int.tryParse(vehRows.first['serverId']?.toString() ?? '');
      }
    } catch (_) {}

    String expectedPrevHash = ServiceRecord.genesisHash;
    for (int i = 0; i < maps.length; i++) {
      final rec = ServiceRecord.fromMap(Map<String, dynamic>.from(maps[i]));
      if (i == 0) {
        // Blok pertama (genesis) harus menggunakan hash genesis 64 nol atau legacy 32 nol
        if (rec.prevHash != expectedPrevHash &&
            rec.prevHash != ServiceRecord.legacyGenesisHash) {
          return false;
        }
      } else {
        // Blok berikutnya harus tersambung tepat ke hash blok sebelumnya
        if (rec.prevHash != expectedPrevHash) {
          return false;
        }
      }

      // Verifikasi integritas isi blok terhadap hash
      if (!rec.verifyHash(serverVehicleId: serverVehicleId)) {
        return false;
      }
      expectedPrevHash = rec.hash;
    }
    return true;
  }

  // === SERVICE PLANS (RENCANA SERVIS) ===
  Future<List<ServicePlan>> getServicePlans({
    required int userId,
    int? vehicleId,
    int? serverVehicleId,
    bool syncRemote = true,
  }) async {
    final db = await database;

    if (syncRemote) {
      try {
        final remotePlans = await ApiService.instance.getServicePlans(
          userId: userId,
          serverVehicleId: serverVehicleId,
        );
        if (remotePlans.isNotEmpty) {
          final existingRows = List<Map<String, dynamic>>.from(
            await db.query(
              'service_plans',
              where: 'userId = ?',
              whereArgs: [userId],
            ) as List,
          );
          final userVehicles = await getVehicles(userId: userId);

          for (final rp in remotePlans) {
            int resolvedLocalVid = rp.vehicleId;
            bool matchedVehicle = false;
            for (final v in userVehicles) {
              if (v.serverId != null &&
                  (v.serverId == rp.serverVehicleId ||
                      v.serverId == rp.vehicleId)) {
                resolvedLocalVid = v.id ?? rp.vehicleId;
                matchedVehicle = true;
                break;
              }
            }
            if (!matchedVehicle) {
              for (final v in userVehicles) {
                if (v.serverId == null && v.id == rp.vehicleId) {
                  resolvedLocalVid = v.id ?? rp.vehicleId;
                  break;
                }
              }
            }
            if (vehicleId != null &&
                resolvedLocalVid != vehicleId &&
                (serverVehicleId == null ||
                    rp.serverVehicleId != serverVehicleId)) {
              continue;
            }

            Map<String, dynamic>? matched;
            for (final er in existingRows) {
              final erSid = int.tryParse(er['serverId']?.toString() ?? '');
              final erLocalId = int.tryParse(er['id']?.toString() ?? '');
              if ((rp.serverId != null && erSid == rp.serverId) ||
                  (rp.localId != null &&
                      erSid == null &&
                      erLocalId == rp.localId)) {
                matched = er;
                break;
              }
            }

            final map = rp
                .copyWith(
                  id: matched != null
                      ? int.tryParse(matched['id']?.toString() ?? '')
                      : null,
                  vehicleId: vehicleId ?? resolvedLocalVid,
                  isSynced: 1,
                )
                .toMap();

            if (matched != null) {
              await db.update(
                'service_plans',
                map,
                where: 'id = ?',
                whereArgs: [matched['id']],
              );
            } else {
              map.remove('id');
              await db.insert('service_plans', map);
            }
          }
        }
      } catch (e) {
        debugPrint('Sinkronisasi service_plans dilewati (offline): $e');
      }
    }

    final List<dynamic> maps;
    if (vehicleId != null) {
      maps = await db.query(
        'service_plans',
        where: 'userId = ? AND vehicleId = ?',
        whereArgs: [userId, vehicleId],
        orderBy: 'id DESC',
      );
    } else {
      maps = await db.query(
        'service_plans',
        where: 'userId = ?',
        whereArgs: [userId],
        orderBy: 'id DESC',
      );
    }

    return maps
        .map((m) => ServicePlan.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<ServicePlan> addServicePlan(
    ServicePlan plan, {
    Vehicle? vehicle,
  }) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();

    final localPlan = plan.copyWith(
      status: ServicePlanStatus.planned,
      serverVehicleId: vehicle?.serverId ?? plan.serverVehicleId,
      createdAt: plan.createdAt,
      updatedAt: now,
      isSynced: 0,
    );

    final insertMap = localPlan.toMap()..remove('id');
    final localId = await db.insert('service_plans', insertMap) as int;
    var saved = localPlan.copyWith(id: localId);

    try {
      int? resolvedServerVid = saved.serverVehicleId;
      if ((resolvedServerVid == null || resolvedServerVid < 1) &&
          vehicle != null) {
        resolvedServerVid =
            await ensureVehicleServerId(vehicle, userId: saved.userId);
      }
      final remote = await ApiService.instance.createServicePlan(
        plan: saved,
        resolvedServerVehicleId: resolvedServerVid,
      );
      if (remote.serverId != null) {
        await db.update(
          'service_plans',
          {
            'serverId': remote.serverId,
            'serverVehicleId': ?resolvedServerVid,
            'isSynced': 1,
          },
          where: 'id = ?',
          whereArgs: [localId],
        );
        saved = saved.copyWith(
          serverId: remote.serverId,
          serverVehicleId: resolvedServerVid ?? saved.serverVehicleId,
          isSynced: 1,
        );
      }
    } catch (e) {
      debugPrint('addServicePlan disimpan lokal (offline): $e');
    }

    return saved;
  }

  Future<ServiceRecord> completeServicePlan({
    required ServicePlan plan,
    required Vehicle vehicle,
    required String title,
    required String date,
    required int mileage,
    required int cost,
    required String workshop,
    String notes = '',
  }) async {
    if (plan.isCompleted || plan.completedServiceRecordId != null) {
      throw StateError('Rencana servis ini sudah diselesaikan sebelumnya.');
    }
    if (plan.isCancelled) {
      throw StateError('Rencana servis yang dibatalkan tidak dapat diselesaikan.');
    }

    final db = await database;
    final vehicleId = vehicle.id ?? plan.vehicleId;
    final existingRecords = await getServiceRecords(vehicleId: vehicleId);
    final prevHash = existingRecords.isNotEmpty
        ? existingRecords.first.hash
        : ServiceRecord.genesisHash;

    final now = DateTime.now();
    final newRecord = ServiceRecord(
      userId: plan.userId,
      vehicleId: vehicleId,
      title: title.trim(),
      serviceType: 'Penggantian',
      date: date,
      mileage: mileage,
      workshop: workshop.trim().isEmpty ? 'Bengkel' : workshop.trim(),
      cost: cost,
      notes: notes.trim(),
      status: 'Selesai',
      prevHash: prevHash,
      timestamp: now.toIso8601String(),
      servicePlanId: plan.id,
    );

    final localSvcId = await db.insert('service_records', newRecord.toMap()) as int;
    var savedRecord = newRecord.copyWith(id: localSvcId);

    // Perbarui status rencana servis menjadi Selesai (mencegah duplikasi)
    if (plan.id != null) {
      await db.update(
        'service_plans',
        {
          'status': ServicePlanStatus.completed,
          'completedServiceRecordId': localSvcId,
          'updatedAt': now.toIso8601String(),
          'isSynced': 0,
        },
        where: 'id = ?',
        whereArgs: [plan.id],
      );
    }

    // Sinkronkan service_record dan service_plan ke server jika online
    try {
      savedRecord = await ensureServiceRecordSynced(
        savedRecord,
        vehicle: vehicle,
        userId: plan.userId,
      );

      int? resolvedServerPlanId = plan.serverId;
      if (resolvedServerPlanId == null || resolvedServerPlanId < 1) {
        final resolvedServerVid = await ensureVehicleServerId(
          vehicle,
          userId: plan.userId,
        );
        final remotePlan = await ApiService.instance.createServicePlan(
          plan: plan,
          resolvedServerVehicleId: resolvedServerVid,
        );
        resolvedServerPlanId = remotePlan.serverId;
        if (resolvedServerPlanId != null && plan.id != null) {
          await db.update(
            'service_plans',
            {
              'serverId': resolvedServerPlanId,
              'serverVehicleId': resolvedServerVid,
            },
            where: 'id = ?',
            whereArgs: [plan.id],
          );
        }
      }

      if (resolvedServerPlanId != null && resolvedServerPlanId > 0) {
        await ApiService.instance.updateServicePlanStatus(
          serverPlanId: resolvedServerPlanId,
          userId: plan.userId,
          status: ServicePlanStatus.completed,
          completedServiceRecordId: savedRecord.serverId ?? localSvcId,
        );
        if (plan.id != null) {
          await db.update(
            'service_plans',
            {'isSynced': 1},
            where: 'id = ?',
            whereArgs: [plan.id],
          );
        }
      }
    } catch (e) {
      debugPrint('Sinkronisasi penyelesaian rencana servis tertunda (offline): $e');
    }

    return savedRecord;
  }

  Future<ServicePlan> cancelServicePlan(ServicePlan plan) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();
    var updated = plan.copyWith(
      status: ServicePlanStatus.cancelled,
      updatedAt: now,
      isSynced: 0,
    );

    if (plan.id != null) {
      await db.update(
        'service_plans',
        {
          'status': ServicePlanStatus.cancelled,
          'updatedAt': now,
          'isSynced': 0,
        },
        where: 'id = ?',
        whereArgs: [plan.id],
      );
    }

    try {
      if (plan.serverId != null && plan.serverId! > 0) {
        final remote = await ApiService.instance.updateServicePlanStatus(
          serverPlanId: plan.serverId!,
          userId: plan.userId,
          status: ServicePlanStatus.cancelled,
        );
        if (remote != null && plan.id != null) {
          await db.update(
            'service_plans',
            {'isSynced': 1},
            where: 'id = ?',
            whereArgs: [plan.id],
          );
          updated = updated.copyWith(isSynced: 1);
        }
      }
    } catch (e) {
      debugPrint('Pembatalan rencana servis disimpan lokal (offline): $e');
    }

    return updated;
  }

  Future<int> syncPendingServicePlans({int? userId}) async {
    final db = await database;
    final prefs = await SharedPreferences.getInstance();
    final currentUserId = userId ?? prefs.getInt('active_user_id') ?? 1;

    final rows = List<Map<String, dynamic>>.from(
      await db.query(
        'service_plans',
        where: 'userId = ? AND isSynced = ?',
        whereArgs: [currentUserId, 0],
      ) as List,
    );

    int syncedCount = 0;
    for (final row in rows) {
      final plan = ServicePlan.fromMap(row);
      try {
        int? resolvedCompletedServerId = plan.completedServiceRecordId;
        if (plan.isCompleted && plan.completedServiceRecordId != null) {
          final svcRows = await db.query(
            'service_records',
            where: 'id = ?',
            whereArgs: [plan.completedServiceRecordId],
            limit: 1,
          ) as List;
          if (svcRows.isNotEmpty) {
            final svcServerId =
                int.tryParse(svcRows.first['serverId']?.toString() ?? '');
            if (svcServerId != null && svcServerId > 0) {
              resolvedCompletedServerId = svcServerId;
            }
          }
        }

        if (plan.serverId == null || plan.serverId! < 1) {
          final vehRows = await db.query(
            'vehicles',
            where: 'id = ?',
            whereArgs: [plan.vehicleId],
            limit: 1,
          ) as List;
          int? serverVid = plan.serverVehicleId;
          if ((serverVid == null || serverVid < 1) && vehRows.isNotEmpty) {
            final veh = Vehicle.fromMap(Map<String, dynamic>.from(vehRows.first));
            serverVid = await ensureVehicleServerId(veh, userId: currentUserId);
          }
          final remote = await ApiService.instance.createServicePlan(
            plan: plan,
            resolvedServerVehicleId: serverVid,
          );
          if (remote.serverId != null && plan.id != null) {
            await db.update(
              'service_plans',
              {
                'serverId': remote.serverId,
                'serverVehicleId': ?serverVid,
                'isSynced': plan.status == ServicePlanStatus.planned ? 1 : 0,
              },
              where: 'id = ?',
              whereArgs: [plan.id],
            );
            if (plan.status != ServicePlanStatus.planned) {
              await ApiService.instance.updateServicePlanStatus(
                serverPlanId: remote.serverId!,
                userId: currentUserId,
                status: plan.status,
                completedServiceRecordId: resolvedCompletedServerId,
              );
              await db.update(
                'service_plans',
                {'isSynced': 1},
                where: 'id = ?',
                whereArgs: [plan.id],
              );
            }
            syncedCount++;
          }
        } else {
          await ApiService.instance.updateServicePlanStatus(
            serverPlanId: plan.serverId!,
            userId: currentUserId,
            status: plan.status,
            completedServiceRecordId: resolvedCompletedServerId,
          );
          if (plan.id != null) {
            await db.update(
              'service_plans',
              {'isSynced': 1},
              where: 'id = ?',
              whereArgs: [plan.id],
            );
          }
          syncedCount++;
        }
      } catch (e) {
        debugPrint('Sync service_plan ${plan.id} tertunda: $e');
      }
    }

    return syncedCount;
  }
  
  // === REMINDERS ===
  Future<List<ReminderItem>> getReminders() async {
    final db = await database;
    final maps = await db.query('reminders', orderBy: 'id DESC');
    return (maps as List)
        .map((m) => ReminderItem.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<int> addReminder(ReminderItem item) async {
    final db = await database;
    return await db.insert('reminders', item.toMap());
  }

  Future<int> deleteReminder(int id) async {
    final db = await database;
    return await db.delete('reminders', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> updateReminder(ReminderItem item) async {
    if (item.id == null) return 0;
    final db = await database;
    return await db.update('reminders', item.toMap(), where: 'id = ?', whereArgs: [item.id]);
  }

  // === TRIPS ===
  Future<List<TripRecord>> getTrips() async {
    final db = await database;
    final maps = await db.query('trips', orderBy: 'id DESC');
    return (maps as List)
        .map((m) => TripRecord.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<int> addTrip(TripRecord trip) async {
    final db = await database;
    return await db.insert('trips', trip.toMap());
  }

  // === USER PROFILE ===
  Future<UserProfile?> getUserProfile() async {
    final db = await database;
    final maps =
        await db.query('user_profile', where: 'id = 1', limit: 1);
    if ((maps as List).isNotEmpty) {
      return UserProfile.fromMap(Map<String, dynamic>.from(maps.first));
    }
    // Jika profil dengan id=1 tidak ditemukan, ambil akun pertama yang ada
    final all = await db.query('user_profile', limit: 1);
    if ((all as List).isNotEmpty) {
      return UserProfile.fromMap(Map<String, dynamic>.from(all.first));
    }
    return null;
  }

  Future<int> updateUserProfile(UserProfile profile) async {
    final db = await database;
    return await db.update(
      'user_profile',
      profile.toMap(),
      where: 'id = ?',
      whereArgs: [profile.id],
    );
  }
}

/// Adaptor database persisten untuk Flutter Web di Google Chrome.
/// Menyimpan tabel SQLite ke dalam HTML5 LocalStorage via SharedPreferences.
class WebDatabaseAdapter {
  final Map<String, List<Map<String, dynamic>>> _tables = {};
  bool _initialized = false;

  static const _storagePrefix = 'drivemate_web_table_';

  Future<void> init() async {
    if (_initialized) return;

    final prefs = await SharedPreferences.getInstance();

    final tableNames = [
      'vehicles',
      'service_records',
      'service_plans',
      'reminders',
      'trips',
      'user_profile',
    ];

    for (final table in tableNames) {
      final jsonStr = prefs.getString('$_storagePrefix$table');
      if (jsonStr != null && jsonStr.isNotEmpty) {
        try {
          final decoded = jsonDecode(jsonStr) as List;
          _tables[table] = decoded
              .map((item) => Map<String, dynamic>.from(item as Map))
              .toList();
        } catch (_) {
          _tables[table] = [];
        }
      } else {
        _tables[table] = [];
      }
    }

    if (_tables['vehicles']!.isEmpty && _tables['user_profile']!.isEmpty) {
      await _seedWebInitialData();
    }

    _initialized = true;
  }

  Future<void> _saveTable(String table) async {
    final prefs = await SharedPreferences.getInstance();
    final data = _tables[table] ?? [];
    await prefs.setString('$_storagePrefix$table', jsonEncode(data));
  }

  Future<void> _seedWebInitialData() async {
    await insert('vehicles', {
      'id': 1,
      'name': 'Civic',
      'brand': 'Honda',
      'year': 2022,
      'plate': 'B 1234 KZ',
      'mileage': 12450,
      'fuelLevel': 65,
      'status': 'Dalam kondisi baik',
      'isPrimary': 1,
      'lastServiceDate': '10 Mar 2025',
      'taxDueDate': '12 Jul 2026',
      'createdAt': DateTime.now().toIso8601String(),
      'isSynced': 1,
    });

    await insert('vehicles', {
      'id': 2,
      'name': 'NMAX',
      'brand': 'Yamaha',
      'year': 2023,
      'plate': 'AB 5678 CD',
      'mileage': 8200,
      'fuelLevel': 80,
      'status': 'Dalam kondisi baik',
      'isPrimary': 0,
      'lastServiceDate': '05 Jan 2025',
      'taxDueDate': '20 Nov 2026',
      'createdAt': DateTime.now().toIso8601String(),
      'isSynced': 1,
    });

    var prevHash =
        '0000000000000000000000000000000000000000000000000000000000000000';

    final rec1 = ServiceRecord(
      vehicleId: 1,
      title: 'Pemeriksaan Rem',
      serviceType: 'Pemeriksaan',
      date: '12 Mei 2024',
      mileage: 6000,
      workshop: 'Honda Workshop',
      cost: 350000,
      notes: 'Pemeriksaan berkala kampas rem depan dan belakang.',
      status: 'Selesai',
      prevHash: prevHash,
      timestamp: '2024-05-12T10:00:00',
    );
    await insert('service_records', rec1.toMap()..['id'] = 1);
    prevHash = rec1.hash;

    final rec2 = ServiceRecord(
      vehicleId: 1,
      title: 'Ganti Filter Udara',
      serviceType: 'Penggantian',
      date: '23 Agu 2024',
      mileage: 8000,
      workshop: 'AutoCare Bengkel',
      cost: 200000,
      notes: 'Penggantian filter udara original OEM Honda.',
      status: 'Selesai',
      prevHash: prevHash,
      timestamp: '2024-08-23T14:30:00',
    );
    await insert('service_records', rec2.toMap()..['id'] = 2);
    prevHash = rec2.hash;

    final rec3 = ServiceRecord(
      vehicleId: 1,
      title: 'Servis Berkala',
      serviceType: 'Servis',
      date: '15 Nov 2024',
      mileage: 10000,
      workshop: 'Honda Workshop',
      cost: 1200000,
      notes: 'Servis 10.000 km komplit: tune up, rotasi ban, cek fluida.',
      status: 'Selesai',
      prevHash: prevHash,
      timestamp: '2024-11-15T09:15:00',
    );
    await insert('service_records', rec3.toMap()..['id'] = 3);
    prevHash = rec3.hash;

    final rec4 = ServiceRecord(
      vehicleId: 1,
      title: 'Ganti Oli Mesin',
      serviceType: 'Servis',
      date: '10 Mar 2025',
      mileage: 12000,
      workshop: 'AutoCare Bengkel',
      cost: 650000,
      notes: 'Ganti oli Fully Synthetic 0W-20 & filter oli.',
      status: 'Selesai',
      prevHash: prevHash,
      timestamp: '2025-03-10T11:00:00',
    );
    await insert('service_records', rec4.toMap()..['id'] = 4);

    await insert('reminders', {
      'id': 1,
      'vehicleId': 1,
      'title': 'Pengingat Servis',
      'message': 'Servis berkala sudah mendekati. Dalam 2.500 km lagi.',
      'category': 'Servis',
      'timeAgo': '2 jam lalu',
      'targetMileage': 15000,
      'isRead': 0,
    });

    await insert('reminders', {
      'id': 2,
      'vehicleId': 1,
      'title': 'Pajak Kendaraan',
      'message': 'Pajak kendaraan Anda akan jatuh tempo pada 12 Jul 2026.',
      'category': 'Pajak',
      'timeAgo': '5 jam lalu',
      'targetDate': '12 Jul 2026',
      'isRead': 0,
    });

    await insert('reminders', {
      'id': 3,
      'vehicleId': 1,
      'title': 'Cuaca Buruk',
      'message': 'Diperkirakan hujan di lokasi Anda pada 1 jam ke depan.',
      'category': 'Sistem',
      'timeAgo': '8 jam lalu',
      'isRead': 0,
    });

    await insert('reminders', {
      'id': 4,
      'vehicleId': 1,
      'title': 'Pembaruan Aplikasi',
      'message': 'Versi terbaru tersedia. Fitur lebih lengkap dan stabil.',
      'category': 'Sistem',
      'timeAgo': '1 hari lalu',
      'isRead': 1,
    });

    await insert('user_profile', {
      'id': 1,
      'name': 'Andi Pratama',
      'email': 'andi@email.com',
      'phone': '081234567890',
      'avatarUrl': null,
      'isBiometricEnabled': 0,
      'token': 'drivemate_jwt_token_sample_123',
      'passwordHash': '123456',
    });

    await insert('trips', {
      'id': 1,
      'destination': 'Bengkel AutoCare',
      'distanceKm': 2.4,
      'durationMinutes': 8,
      'date': '2026-10-20',
      'startLocation': 'Lokasi Anda',
      'notes': 'Perjalanan menuju bengkel servis terdekat',
    });
  }

  Future<List<Map<String, dynamic>>> query(
    String table, {
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
    int? limit,
  }) async {
    await init();
    final list = _tables[table] ?? [];
    var results = List<Map<String, dynamic>>.from(list);

    if (where != null && whereArgs != null) {
      if (where.contains('userId = ? AND vehicleId = ?') && whereArgs.length >= 2) {
        results = results
            .where((item) =>
                item['userId'] == whereArgs[0] &&
                item['vehicleId'] == whereArgs[1])
            .toList();
      } else if (where.contains('userId = ? AND isSynced = ?') &&
          whereArgs.length >= 2) {
        results = results
            .where((item) =>
                item['userId'] == whereArgs[0] &&
                item['isSynced'] == whereArgs[1])
            .toList();
      } else if (where.contains('userId = ?')) {
        final targetUid = whereArgs.first;
        results = results.where((item) => item['userId'] == targetUid).toList();
      } else if (where.contains('id IN (')) {
        results = results
            .where((item) => whereArgs.contains(item['id']))
            .toList();
      } else if (where.contains('id = ?')) {
        final targetId = whereArgs.first;
        results = results.where((item) => item['id'] == targetId).toList();
      } else if (where.contains('isPrimary = ?')) {
        final val = whereArgs.first;
        results = results.where((item) => item['isPrimary'] == val).toList();
      } else if (where.contains('vehicleId = ?')) {
        final targetVehicleId = whereArgs.first;
        results = results
            .where((item) => item['vehicleId'] == targetVehicleId)
            .toList();
      } else if (where.contains('email = ?') || where.contains('phone = ?')) {
        results = results.where((item) {
          final emailMatches = whereArgs.contains(item['email']);
          final phoneMatches = whereArgs.contains(item['phone']);
          return emailMatches || phoneMatches;
        }).toList();
      } else if (where.contains('isSynced = ?')) {
        final targetSync = whereArgs.first;
        results =
            results.where((item) => item['isSynced'] == targetSync).toList();
      }
    }

    if (orderBy != null) {
      if (orderBy.contains('isPrimary DESC')) {
        results.sort((a, b) {
          final pa = (a['isPrimary'] as int? ?? 0);
          final pb = (b['isPrimary'] as int? ?? 0);
          if (pb != pa) return pb.compareTo(pa);
          return ((a['id'] as int? ?? 0)).compareTo(b['id'] as int? ?? 0);
        });
      } else if (orderBy.contains('id DESC')) {
        results.sort((a, b) =>
            ((b['id'] as int? ?? 0)).compareTo(a['id'] as int? ?? 0));
      } else if (orderBy.contains('id ASC')) {
        results.sort((a, b) =>
            ((a['id'] as int? ?? 0)).compareTo(b['id'] as int? ?? 0));
      }
    }

    if (limit != null && results.length > limit) {
      results = results.sublist(0, limit);
    }

    return results;
  }

  Future<int> insert(String table, Map<String, dynamic> values) async {
    await init();
    final list = _tables[table] ?? [];
    final map = Map<String, dynamic>.from(values);

    if (map['id'] == null) {
      int maxId = 0;
      for (final item in list) {
        final currentId = item['id'] as int? ?? 0;
        if (currentId > maxId) maxId = currentId;
      }
      map['id'] = maxId + 1;
    }

    list.add(map);
    _tables[table] = list;
    await _saveTable(table);
    return map['id'] as int;
  }

  Future<int> update(
    String table,
    Map<String, dynamic> values, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    await init();
    final list = _tables[table] ?? [];
    int updatedCount = 0;

    for (int i = 0; i < list.length; i++) {
      bool shouldUpdate = false;

      if (where == null) {
        shouldUpdate = true;
      } else if (where.contains('id = ?') && whereArgs != null) {
        shouldUpdate = list[i]['id'] == whereArgs.first;
      } else if (where.contains('id != ?') && whereArgs != null) {
        shouldUpdate = list[i]['id'] != whereArgs.first;
      } else if (where.contains('isSynced = ?') && whereArgs != null) {
        shouldUpdate = list[i]['isSynced'] == whereArgs.first;
      }

      if (shouldUpdate) {
        list[i] = {...list[i], ...values};
        updatedCount++;
      }
    }

    _tables[table] = list;
    await _saveTable(table);
    return updatedCount;
  }

  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    await init();
    final list = _tables[table] ?? [];
    int initialLength = list.length;

    if (where != null && where.contains('id = ?') && whereArgs != null) {
      final targetId = whereArgs.first;
      list.removeWhere((item) => item['id'] == targetId);
    } else {
      list.clear();
    }

    _tables[table] = list;
    await _saveTable(table);
    return initialLength - list.length;
  }

  Future<void> execute(String sql) async {
    // No-op untuk query DDL di Web
  }
}
