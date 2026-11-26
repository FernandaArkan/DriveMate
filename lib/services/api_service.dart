import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../api_config.dart';
import '../models/service_plan.dart';
import '../models/service_record.dart';
import '../models/vehicle.dart';

class ApiResponse<T> {
  ApiResponse({
    required this.isSuccess,
    this.data,
    this.message,
    this.statusCode,
  });

  final bool isSuccess;
  final T? data;
  final String? message;
  final int? statusCode;
}

class ApiService {
  ApiService._internal();
  static final ApiService instance = ApiService._internal();

  // Konfigurasi Base URL Backend (dapat disesuaikan dengan server lokal / cloud)
  final String baseUrl = ApiConfig.baseUrl;
  final Duration timeoutDuration = const Duration(seconds: 10);

  Map<String, String> _headers({String? token}) {
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  String _formatNonJsonErrorMessage(int statusCode, String rawBody) {
    final trimmed = rawBody.trim();
    final lower = trimmed.toLowerCase();
    final isHtml = lower.contains('<html') ||
        lower.contains('<!doctype') ||
        lower.contains('<head') ||
        lower.contains('<body') ||
        lower.contains('<title');

    if (statusCode == 404) {
      return 'Endpoint API tidak ditemukan di server (404). Pastikan layanan backend API terbaru sudah terpasang.';
    }
    if (statusCode == 503) {
      return 'Server backend sedang bersiap atau tidak tersedia sementara (503). Silakan coba beberapa saat lagi.';
    }
    if (statusCode == 502 || statusCode == 504) {
      return 'Gangguan gateway server ($statusCode). Silakan coba beberapa saat lagi.';
    }
    if (isHtml || trimmed.isEmpty) {
      return 'Respon server tidak valid ($statusCode).';
    }
    return 'Respon server tidak valid ($statusCode).';
  }

  Future<ApiResponse<Map<String, dynamic>>> post(
    String endpoint, {
    required Map<String, dynamic> body,
    String? token,
    Duration? timeout,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl$endpoint');
      final response = await http
          .post(
            uri,
            headers: _headers(token: token),
            body: jsonEncode(body),
          )
          .timeout(timeout ?? timeoutDuration);

      Map<String, dynamic> data = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          data = decoded;
        } else if (decoded is Map) {
          data = Map<String, dynamic>.from(decoded);
        } else {
          return ApiResponse(
            isSuccess: false,
            statusCode: response.statusCode,
            message: _formatNonJsonErrorMessage(
              response.statusCode,
              response.body,
            ),
          );
        }
      } catch (_) {
        // Tangani jika response bukan format JSON (seperti halaman error HTML/proxy)
        return ApiResponse(
          isSuccess: false,
          statusCode: response.statusCode,
          message: _formatNonJsonErrorMessage(
            response.statusCode,
            response.body,
          ),
        );
      }

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ApiResponse(
          isSuccess: true,
          data: data,
          statusCode: response.statusCode,
        );
      } else {
        return ApiResponse(
          isSuccess: false,
          data: data,
          message: data['message'] as String? ?? 'Terjadi kesalahan pada server (${response.statusCode}).',
          statusCode: response.statusCode,
        );
      }
    } on TimeoutException {
      return ApiResponse(
        isSuccess: false,
        message: 'Koneksi waktu habis (Timeout). Periksa koneksi internet Anda.',
      );
    } catch (e) {
      debugPrint('ApiService Error: $e');
      return ApiResponse(
        isSuccess: false,
        message: 'Tidak dapat terhubung ke server backend ($e). Menggunakan mode offline.',
      );
    }
  }

  Future<ApiResponse<dynamic>> get(
    String endpoint, {
    String? token,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl$endpoint');
      final response = await http
          .get(
            uri,
            headers: _headers(token: token),
          )
          .timeout(timeoutDuration);

      dynamic data;
      try {
        data = jsonDecode(response.body);
      } catch (_) {
        return ApiResponse(
          isSuccess: false,
          statusCode: response.statusCode,
          message: _formatNonJsonErrorMessage(
            response.statusCode,
            response.body,
          ),
        );
      }

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ApiResponse(
          isSuccess: true,
          data: data,
          statusCode: response.statusCode,
        );
      } else {
        final serverMsg =
            data is Map ? data['message']?.toString() : null;
        return ApiResponse(
          isSuccess: false,
          data: data,
          message: (serverMsg != null && serverMsg.trim().isNotEmpty)
              ? serverMsg
              : 'Gagal mengambil data dari server (${response.statusCode}).',
          statusCode: response.statusCode,
        );
      }
    } on TimeoutException {
      return ApiResponse(
        isSuccess: false,
        message: 'Waktu koneksi habis (Timeout).',
      );
    } catch (e) {
      debugPrint('ApiService Get Error: $e');
      return ApiResponse(
        isSuccess: false,
        message: 'Koneksi server gagal. Data lokal tetap aman.',
      );
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> put(
    String endpoint, {
    required Map<String, dynamic> body,
    String? token,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl$endpoint');
      final response = await http
          .put(
            uri,
            headers: _headers(token: token),
            body: jsonEncode(body),
          )
          .timeout(timeoutDuration);

      Map<String, dynamic> data = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          data = decoded;
        } else if (decoded is Map) {
          data = Map<String, dynamic>.from(decoded);
        } else {
          return ApiResponse(
            isSuccess: false,
            statusCode: response.statusCode,
            message: _formatNonJsonErrorMessage(
              response.statusCode,
              response.body,
            ),
          );
        }
      } catch (_) {
        return ApiResponse(
          isSuccess: false,
          statusCode: response.statusCode,
          message: _formatNonJsonErrorMessage(
            response.statusCode,
            response.body,
          ),
        );
      }

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ApiResponse(
          isSuccess: true,
          data: data,
          statusCode: response.statusCode,
        );
      } else {
        return ApiResponse(
          isSuccess: false,
          data: data,
          message: data['message'] as String? ?? 'Gagal memperbarui data.',
          statusCode: response.statusCode,
        );
      }
    } on TimeoutException {
      return ApiResponse(
        isSuccess: false,
        message: 'Waktu koneksi habis (Timeout).',
      );
    } catch (e) {
      debugPrint('ApiService Put Error: $e');
      return ApiResponse(
        isSuccess: false,
        message: 'Gagal terhubung ke server ($e).',
      );
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> delete(
    String endpoint, {
    String? token,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl$endpoint');
      final response = await http
          .delete(
            uri,
            headers: _headers(token: token),
          )
          .timeout(timeoutDuration);

      Map<String, dynamic> data = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          data = decoded;
        } else if (decoded is Map) {
          data = Map<String, dynamic>.from(decoded);
        } else {
          return ApiResponse(
            isSuccess: false,
            statusCode: response.statusCode,
            message: _formatNonJsonErrorMessage(
              response.statusCode,
              response.body,
            ),
          );
        }
      } catch (_) {
        return ApiResponse(
          isSuccess: false,
          statusCode: response.statusCode,
          message: _formatNonJsonErrorMessage(
            response.statusCode,
            response.body,
          ),
        );
      }

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ApiResponse(
          isSuccess: true,
          data: data,
          statusCode: response.statusCode,
        );
      } else {
        return ApiResponse(
          isSuccess: false,
          data: data,
          message: data['message'] as String? ?? 'Gagal menghapus data.',
          statusCode: response.statusCode,
        );
      }
    } on TimeoutException {
      return ApiResponse(
        isSuccess: false,
        message: 'Waktu koneksi habis (Timeout).',
      );
    } catch (e) {
      debugPrint('ApiService Delete Error: $e');
      return ApiResponse(
        isSuccess: false,
        message: 'Gagal terhubung ke server ($e).',
      );
    }
  }

  // === VEHICLES API ===

  Future<List<Vehicle>> getVehicles({int userId = 1, String? token}) async {
    try {
      final response = await get('/api/vehicles.php?user_id=$userId', token: token);
      if (response.isSuccess && response.data != null && response.data['data'] is List) {
        final list = response.data['data'] as List;
        return list.map((item) {
          final v = Vehicle.fromMap(Map<String, dynamic>.from(item));
          return v.serverId == null && v.id != null ? v.copyWith(serverId: v.id) : v;
        }).toList();
      }
    } catch (e) {
      debugPrint('Error getVehicles from API: $e');
    }
    return [];
  }


  Future<Vehicle> addVehicle({
    required Vehicle vehicle,
    int userId = 1,
    String? token,
  }) async {
    final response = await post(
      '/api/vehicles.php',
      body: vehicle.toApiMap(userId: userId),
      token: token,
    );

    if (!response.isSuccess || response.data == null) {
      throw Exception(
        response.message ?? 'Gagal menambahkan kendaraan ke server.',
      );
    }

    final responseData = response.data!;
    final vehicleData = responseData['data'];

    if (vehicleData is! Map) {
      throw Exception(
        'Respons server tidak berisi data kendaraan yang valid.',
      );
    }

    final remoteVehicle = Vehicle.fromMap(
      Map<String, dynamic>.from(vehicleData),
    );

    if (remoteVehicle.id == null) {
      throw Exception('ID kendaraan dari server tidak ditemukan.');
    }

    return remoteVehicle;
  }


  Future<Vehicle?> updateVehicle({
    required Vehicle vehicle,
    int userId = 1,
    String? token,
  }) async {
    final map = vehicle.toApiMap(userId: userId);
    map['id'] = vehicle.serverId;

    final response = await put(
      '/api/vehicles.php',
      body: map,
      token: token,
    );

    if (response.isSuccess && response.data != null && response.data!['data'] != null) {
      return Vehicle.fromMap(Map<String, dynamic>.from(response.data!['data']));
    }
    return null;
  }

  Future<bool> deleteVehicle({
    required int id,
    int userId = 1,
    String? token,
  }) async {
    final response = await delete(
      '/api/vehicles.php?id=$id&user_id=$userId',
      token: token,
    );
    return response.isSuccess;
  }

  Future<bool> syncVehicles({
    required List<Vehicle> vehicles,
    int userId = 1,
    String? token,
  }) async {
    final response = await post(
      '/api/vehicles.php',
      body: {
        'action': 'sync',
        'user_id': userId,
        'vehicles': vehicles.map((v) => v.toApiMap(userId: userId)).toList(),
      },
      token: token,
    );
    return response.isSuccess;
  }

  // === SERVICE RECORDS API ===

  Future<List<ServiceRecord>> getServiceRecords({
    required int userId,
    int? serverVehicleId,
    String? token,
  }) async {
    try {
      final vehicleParam =
          serverVehicleId != null ? '&vehicle_id=$serverVehicleId' : '';
      final response = await get(
        '/api/service_records.php?user_id=$userId$vehicleParam',
        token: token,
      );
      if (response.isSuccess &&
          response.data != null &&
          response.data['data'] is List) {
        final list = response.data['data'] as List;
        return list.map((item) {
          final map = Map<String, dynamic>.from(item as Map);
          final remoteId = int.tryParse(map['id']?.toString() ?? '');
          return ServiceRecord.fromMap({
            ...map,
            'serverId': remoteId,
            'isSynced': 1,
          });
        }).toList();
      }
    } catch (e) {
      debugPrint('Error getServiceRecords from API: $e');
    }
    return [];
  }

  Future<ServiceRecord> createServiceRecord({
    required ServiceRecord record,
    required int userId,
    required int serverVehicleId,
    String? token,
  }) async {
    final response = await post(
      '/api/service_records.php',
      body: record.toApiMap(
        userId: userId,
        serverVehicleId: serverVehicleId,
      ),
      token: token,
      timeout: const Duration(seconds: 15),
    );

    if (!response.isSuccess || response.data == null) {
      throw Exception(
        response.message ?? 'Gagal menyimpan catatan servis ke server.',
      );
    }

    final data = response.data!['data'];
    if (data is! Map) {
      throw Exception('Respons server catatan servis tidak valid.');
    }

    final map = Map<String, dynamic>.from(data);
    final remoteId = int.tryParse(map['id']?.toString() ?? '');
    if (remoteId == null || remoteId < 1) {
      throw Exception('ID catatan servis dari server tidak valid.');
    }

    return record.copyWith(
      serverId: remoteId,
      userId: userId,
      isSynced: 1,
    );
  }

  // === SERVICE PLANS API ===

  Future<List<ServicePlan>> getServicePlans({
    required int userId,
    int? serverVehicleId,
    String? token,
  }) async {
    try {
      final vehicleParam =
          serverVehicleId != null ? '&vehicle_id=$serverVehicleId' : '';
      final response = await get(
        '/api/service_plans.php?user_id=$userId$vehicleParam',
        token: token,
      );
      if (response.isSuccess &&
          response.data != null &&
          response.data['data'] is List) {
        final list = response.data['data'] as List;
        return list.map((item) {
          final map = Map<String, dynamic>.from(item as Map);
          final remoteId = int.tryParse(map['id']?.toString() ?? '');
          final remoteVid = int.tryParse(map['vehicle_id']?.toString() ?? '');
          return ServicePlan.fromMap({
            ...map,
            'serverId': remoteId,
            'serverVehicleId': remoteVid,
            'isSynced': 1,
          });
        }).toList();
      }
    } catch (e) {
      debugPrint('Error getServicePlans from API: $e');
    }
    return [];
  }

  Future<ServicePlan> createServicePlan({
    required ServicePlan plan,
    int? resolvedServerVehicleId,
    String? token,
  }) async {
    final response = await post(
      '/api/service_plans.php',
      body: plan.toApiMap(resolvedServerVehicleId: resolvedServerVehicleId),
      token: token,
      timeout: const Duration(seconds: 15),
    );

    if (!response.isSuccess || response.data == null) {
      throw Exception(
        response.message ?? 'Gagal menyimpan rencana servis ke server.',
      );
    }

    final data = response.data!['data'];
    if (data is! Map) {
      throw Exception('Respons server rencana servis tidak valid.');
    }

    final map = Map<String, dynamic>.from(data);
    final remoteId = int.tryParse(map['id']?.toString() ?? '');
    return plan.copyWith(
      serverId: remoteId,
      serverVehicleId: resolvedServerVehicleId ?? plan.serverVehicleId,
      isSynced: 1,
    );
  }

  Future<ServicePlan?> updateServicePlanStatus({
    required int serverPlanId,
    required int userId,
    required String status,
    int? completedServiceRecordId,
    String? token,
  }) async {
    final response = await put(
      '/api/service_plans.php',
      body: {
        'id': serverPlanId,
        'user_id': userId,
        'status': status,
        'completed_service_record_id': ?completedServiceRecordId,
      },
      token: token,
    );

    if (response.isSuccess &&
        response.data != null &&
        response.data!['data'] is Map) {
      final map = Map<String, dynamic>.from(response.data!['data'] as Map);
      return ServicePlan.fromMap({
        ...map,
        'serverId': int.tryParse(map['id']?.toString() ?? ''),
        'isSynced': 1,
      });
    }
    return null;
  }

  Future<bool> deleteServicePlan({
    required int serverPlanId,
    required int userId,
    String? token,
  }) async {
    final response = await delete(
      '/api/service_plans.php?id=$serverPlanId&user_id=$userId',
      token: token,
    );
    return response.isSuccess;
  }
}
