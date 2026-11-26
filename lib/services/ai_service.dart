import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../models/ai_recommendation.dart';
import '../models/vehicle.dart';
import 'api_service.dart';

class AiChatMessage {
  AiChatMessage({
    required this.text,
    required this.isUser,
    required this.time,
    this.isError = false,
  });

  final String text;
  final bool isUser;
  final String time;
  final bool isError;
}

class AiServiceException implements Exception {
  final String message;
  const AiServiceException(this.message);

  @override
  String toString() => message;
}

class AiService {
  AiService._internal();
  static final AiService instance = AiService._internal();

  /// Menandai apakah sedang ada permintaan AI yang aktif berjalan
  bool _isRequestInFlight = false;
  bool _isRecommendationInFlight = false;

  /// Mengirim permintaan rekomendasi produk/komponen otomotif berdasarkan
  /// kendaraan pengguna yang dipilih dan kategori preset.
  Future<VehicleRecommendationResult> getVehicleRecommendations({
    required Vehicle vehicle,
    required String category,
    String? subCategory,
    String? goalPreset,
  }) async {
    final cleanCategory = category.trim();
    final isAllowed = AiRecommendationPresets.categories
        .any((c) => c.name == cleanCategory);
    if (!isAllowed) {
      throw const AiServiceException(
        'Kategori rekomendasi harus dipilih dari daftar preset yang tersedia.',
      );
    }

    if (_isRecommendationInFlight) {
      throw const AiServiceException(
        'Permintaan rekomendasi AI sebelumnya masih berlangsung. Mohon tunggu.',
      );
    }

    _isRecommendationInFlight = true;
    try {
      final vehiclePayload = <String, dynamic>{
        if (vehicle.serverId != null) 'id': vehicle.serverId,
        'brand': vehicle.brand.trim(),
        'model': vehicle.name.trim(),
        'name': vehicle.name.trim(),
        'year': vehicle.year,
        'mileage': vehicle.mileage,
        if (vehicle.vehicleType != null &&
            vehicle.vehicleType!.trim().isNotEmpty)
          'vehicle_type': vehicle.vehicleType!.trim(),
        if (vehicle.engineSpec != null && vehicle.engineSpec!.trim().isNotEmpty)
          'engine_spec': vehicle.engineSpec!.trim(),
      };

      final extraContext = (goalPreset != null && goalPreset.trim().isNotEmpty)
          ? 'Tujuan kebutuhan: ${goalPreset.trim()}'
          : '';

      final apiResponse = await ApiService.instance.post(
        '/api/ai.php',
        body: {
          'mode': 'vehicle_recommendation',
          'category': cleanCategory,
          if (subCategory != null && subCategory.trim().isNotEmpty)
            'sub_category': subCategory.trim(),
          if (extraContext.isNotEmpty) 'message': extraContext,
          'vehicle': vehiclePayload,
        },
        timeout: const Duration(seconds: 45),
      );

      if (apiResponse.isSuccess && apiResponse.data != null) {
        final data = apiResponse.data!;
        final recMap = data['recommendations_data'];
        if (recMap is Map) {
          final parsed = VehicleRecommendationResult.fromApiMap(
            Map<String, dynamic>.from(recMap),
            rawReply: data['reply']?.toString() ?? '',
          );
          if (parsed.items.isNotEmpty) {
            return parsed;
          }
        }
      }

      // Fallback kompatibilitas jika server remote masih menjalankan ai.php versi chat-only
      if (apiResponse.isSuccess || apiResponse.statusCode == 400) {
        final fallbackPrompt = _buildStructuredFallbackPrompt(
          vehicle: vehicle,
          category: cleanCategory,
          subCategory: subCategory,
          goalPreset: goalPreset,
        );
        final fallbackRes = await ApiService.instance.post(
          '/api/ai.php',
          body: {'message': fallbackPrompt},
          timeout: const Duration(seconds: 45),
        );
        if (fallbackRes.isSuccess && fallbackRes.data != null) {
          final replyStr = fallbackRes.data!['reply']?.toString() ?? '';
          final extracted = _extractJsonMap(replyStr);
          if (extracted != null) {
            final parsed = VehicleRecommendationResult.fromApiMap(
              extracted,
              rawReply: replyStr,
            );
            if (parsed.items.isNotEmpty) {
              final missing = <String>[];
              if (vehicle.vehicleType == null ||
                  vehicle.vehicleType!.trim().isEmpty) {
                missing.add('Jenis kendaraan');
              }
              if (vehicle.engineSpec == null ||
                  vehicle.engineSpec!.trim().isEmpty) {
                missing.add('Kapasitas/spesifikasi mesin');
              }
              if (missing.isNotEmpty && !parsed.needsMoreVehicleInfo) {
                return VehicleRecommendationResult(
                  summary: parsed.summary,
                  needsMoreVehicleInfo: true,
                  missingInfoNote: parsed.missingInfoNote.isNotEmpty
                      ? parsed.missingInfoNote
                      : 'Informasi kendaraan belum lengkap (${missing.join(', ')}). Lengkapi data kendaraan untuk rekomendasi yang lebih akurat.',
                  items: parsed.items,
                  rawReply: parsed.rawReply,
                );
              }
              return parsed;
            }
          }
        }

        if (apiResponse.isSuccess) {
          throw const AiServiceException(
            'AI tidak menghasilkan daftar rekomendasi produk yang lengkap. Silakan coba lagi.',
          );
        }
      }

      final cleanErrorMsg =
          _sanitizeErrorMessage(apiResponse.message, apiResponse.statusCode);
      throw AiServiceException(cleanErrorMsg);
    } on TimeoutException {
      throw const AiServiceException(
        'Waktu koneksi ke server AI habis (Timeout). Periksa koneksi internet Anda atau coba kembali.',
      );
    } on AiServiceException {
      rethrow;
    } catch (e) {
      debugPrint('AiService Recommendation Error: $e');
      final errStr = _sanitizeErrorMessage(e.toString(), null);
      throw AiServiceException('Gagal mendapatkan rekomendasi AI: $errStr');
    } finally {
      _isRecommendationInFlight = false;
    }
  }

  /// Mengirim pertanyaan ke backend AI DriveMate yang terhubung ke Google Gemini API.
  Future<String> askAi(String query, {List<AiChatMessage>? history}) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) {
      throw const AiServiceException('Pertanyaan tidak boleh kosong.');
    }

    if (_isRequestInFlight) {
      throw const AiServiceException('Permintaan AI sebelumnya masih berlangsung. Mohon tunggu respon selesai.');
    }

    _isRequestInFlight = true;

    try {
      // Siapkan riwayat percakapan:
      // Abaikan pesan error dan lewati pesan bot pembuka agar giliran pertama riwayat diawali oleh user
      List<Map<String, String>> historyPayload = [];
      if (history != null && history.isNotEmpty) {
        final validMessages = history.where((m) => !m.isError).toList();
        // Cegah duplikasi jika pesan terakhir di history adalah pertanyaan saat ini
        if (validMessages.isNotEmpty && validMessages.last.isUser && validMessages.last.text.trim() == cleanQuery) {
          validMessages.removeLast();
        }
        final contextMessages = validMessages.skipWhile((m) => !m.isUser).toList();
        historyPayload = contextMessages
            .take(6)
            .map((m) => {
                  'role': m.isUser ? 'user' : 'assistant',
                  'content': m.text,
                })
            .toList();
      }

      // Hubungkan ke backend AI endpoint (/api/ai.php) dengan batas waktu 35 detik
      // (Memberikan toleransi cukup untuk retry bertahap 503 di backend)
      final apiResponse = await ApiService.instance.post(
        '/api/ai.php',
        body: {
          'message': cleanQuery,
          if (historyPayload.isNotEmpty) 'history': historyPayload,
        },
        timeout: const Duration(seconds: 35),
      );

      // Tangani jika response backend sukses (HTTP 2xx)
      if (apiResponse.isSuccess && apiResponse.data != null) {
        final data = apiResponse.data!;
        final reply = data['reply'] ?? data['message'] ?? data['answer'] ?? data['data'];
        if (reply != null && reply.toString().trim().isNotEmpty) {
          return reply.toString().trim();
        }
        throw const AiServiceException('Model Gemini AI tidak menghasilkan respon teks.');
      }

      // Jika backend merespons error (misal API key belum dikonfigurasi, kuota habis, error upstream Gemini 503)
      final rawErrorMsg = apiResponse.message;
      final cleanErrorMsg = _sanitizeErrorMessage(rawErrorMsg, apiResponse.statusCode);
      throw AiServiceException(cleanErrorMsg);
    } on TimeoutException {
      throw const AiServiceException(
        'Waktu koneksi ke server AI habis (Timeout). Mohon periksa koneksi internet Anda atau coba kembali beberapa saat lagi.',
      );
    } on AiServiceException {
      rethrow;
    } catch (e) {
      debugPrint('AiService Error: $e');
      final errStr = _sanitizeErrorMessage(e.toString(), null);
      throw AiServiceException('Gagal terhubung ke server AI: $errStr');
    } finally {
      _isRequestInFlight = false;
    }
  }

  /// Membersihkan respon error server agar tidak pernah menampilkan kode HTML mentah di ruang obrolan
  static String _sanitizeErrorMessage(String? raw, int? statusCode) {
    if (raw == null || raw.trim().isEmpty) {
      return 'Terjadi kesalahan saat menghubungi server AI (${statusCode ?? "tanpa kode status"}).';
    }

    final trimmed = raw.trim();
    final containsHtml = trimmed.contains('<html') ||
        trimmed.contains('<!DOCTYPE') ||
        trimmed.contains('<head') ||
        trimmed.contains('<body') ||
        trimmed.contains('<div');

    if (statusCode == 503 || trimmed.contains('503')) {
      return 'Layanan AI sedang mengalami lonjakan beban/permintaan tinggi (HTTP 503). Silakan coba ajukan kembali permintaan Anda dalam beberapa saat.';
    }

    if (statusCode == 504 || trimmed.contains('504')) {
      return 'Server mengalami batas waktu respon (HTTP 504 Gateway Timeout). Silakan coba beberapa saat lagi.';
    }

    if (statusCode == 502 || trimmed.contains('502')) {
      return 'Gagal terhubung ke upstream AI (HTTP 502 Bad Gateway). Silakan coba beberapa saat lagi.';
    }

    if (containsHtml) {
      return 'Server mengembalikan halaman respon error (${statusCode ?? "HTTP Error"}). Silakan coba beberapa saat lagi.';
    }

    return trimmed;
  }

  static String _buildStructuredFallbackPrompt({
    required Vehicle vehicle,
    required String category,
    String? subCategory,
    String? goalPreset,
  }) {
    final catLabel = (subCategory != null && subCategory.trim().isNotEmpty)
        ? '$category (${subCategory.trim()})'
        : category;
    final vType = vehicle.vehicleType?.trim().isNotEmpty == true
        ? vehicle.vehicleType!.trim()
        : 'Belum diisi';
    final vEngine = vehicle.engineSpec?.trim().isNotEmpty == true
        ? vehicle.engineSpec!.trim()
        : 'Belum diisi';
    final goal = (goalPreset != null && goalPreset.trim().isNotEmpty)
        ? goalPreset.trim()
        : 'Perawatan Standar';

    return '''Kamu adalah AI Vehicle Recommendation Engine. Berikan 2 alternatif produk otomotif nyata untuk kategori "$catLabel" ($goal) sesuai data kendaraan berikut:
- Merek: ${vehicle.brand}
- Model: ${vehicle.name}
- Tahun: ${vehicle.year}
- Jenis Kendaraan: $vType
- Spesifikasi Mesin: $vEngine
- Odometer: ${vehicle.mileage} km

Aturan: Jangan mengarang spesifikasi kendaraan yang belum diisi. Jika Jenis atau Spesifikasi Mesin belum diisi, set needs_more_vehicle_info=true dan jelaskan di missing_info_note. Sampaikan ketidakpastian di uncertainty_note jika kompatibilitas varian belum pasti.
Balas HANYA JSON valid tanpa teks lain:
{"summary":"...","needs_more_vehicle_info":false,"missing_info_note":"","recommendations":[{"product_name":"...","brand":"...","specifications":"...","vehicle_compatibility":"...","pros":["..."],"cons":["..."],"recommendation_reason":"...","uncertainty_note":""}]}''';
  }

  static Map<String, dynamic>? _extractJsonMap(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    String candidate = trimmed;
    final fenced = RegExp(r'```(?:json)?\s*(\{[\s\S]*\})\s*```').firstMatch(trimmed);
    if (fenced != null && fenced.group(1) != null) {
      candidate = fenced.group(1)!;
    } else {
      final first = trimmed.indexOf('{');
      final last = trimmed.lastIndexOf('}');
      if (first != -1 && last > first) {
        candidate = trimmed.substring(first, last + 1);
      }
    }
    try {
      final decoded = jsonDecode(candidate);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return null;
  }
}
