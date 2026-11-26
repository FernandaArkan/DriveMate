import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../database/database_helper.dart';
import '../localization/app_localizations.dart';
import '../models/ai_recommendation.dart';
import '../models/blockchain_document.dart';
import '../models/service_plan.dart';
import '../models/service_record.dart';
import '../models/vehicle.dart';
import '../repositories/user_repository.dart';
import '../repositories/vehicle_repository.dart';
import '../services/blockchain_document_service.dart';
import '../services/currency_service.dart';
import '../theme/app_theme.dart';
import 'add_service_page.dart';

class ServiceHistoryPage extends StatefulWidget {
  const ServiceHistoryPage({super.key, this.initialVehicle});

  final Vehicle? initialVehicle;

  @override
  State<ServiceHistoryPage> createState() => _ServiceHistoryPageState();
}

class _ServiceHistoryPageState extends State<ServiceHistoryPage> {
  final DatabaseHelper _dbHelper = DatabaseHelper.instance;
  final VehicleRepository _repo = VehicleRepository.instance;
  Vehicle? _selectedVehicle;
  List<ServiceRecord> _records = [];
  List<ServicePlan> _plans = [];
  bool _isLoading = true;
  int _activeTab = 0; // 0 = Riwayat Servis (Blockchain), 1 = Rencana Servis
  String _selectedFilter = 'Semua';
  String _selectedPlanFilter = 'Semua';
  bool _isChainValid = true;
  final Map<int, BlockchainDocument> _docCache = {};
  final Set<int> _generatingIds = <int>{};

  @override
  void initState() {
    super.initState();
    _repo.addListener(_onRepoUpdated);
    CurrencyService.instance.addListener(_onSettingsUpdated);
    _selectedVehicle = widget.initialVehicle;
    _initData();
  }

  @override
  void dispose() {
    _repo.removeListener(_onRepoUpdated);
    CurrencyService.instance.removeListener(_onSettingsUpdated);
    super.dispose();
  }

  void _onSettingsUpdated() {
    if (mounted) setState(() {});
  }

  void _onRepoUpdated() {
    if (mounted) {
      _syncVehicle();
      _loadRecords();
    }
  }

  void _syncVehicle() {
    if (_selectedVehicle != null) {
      final matches = _repo.vehicles.where((v) => v.id == _selectedVehicle!.id);
      if (matches.isNotEmpty) {
        _selectedVehicle = matches.first;
        return;
      }
    }
    _selectedVehicle = widget.initialVehicle ??
        _repo.primaryVehicle ??
        (_repo.vehicles.isNotEmpty ? _repo.vehicles.first : null);
  }

  Future<void> _initData() async {
    if (_repo.vehicles.isEmpty) {
      await _repo.loadVehicles();
    }
    _syncVehicle();
    await _loadRecords();
  }

  Future<void> _loadRecords() async {
    setState(() => _isLoading = true);
    final vehicle = _selectedVehicle;
    if (vehicle == null || vehicle.id == null) {
      if (mounted) {
        setState(() {
          _records = [];
          _plans = [];
          _isChainValid = true;
          _isLoading = false;
        });
      }
      return;
    }

    final userId = UserRepository.instance.currentUser?.id ?? 1;
    final records = await _dbHelper.getServiceRecords(
      vehicleId: vehicle.id,
      serverVehicleId: vehicle.serverId,
      userId: userId,
      syncRemote: true,
    );
    final plans = await _dbHelper.getServicePlans(
      userId: userId,
      vehicleId: vehicle.id,
      serverVehicleId: vehicle.serverId,
    );
    final isChainValid =
        await _dbHelper.verifyBlockchainIntegrity(vehicleId: vehicle.id);

    if (mounted) {
      setState(() {
        _records = records;
        _plans = plans;
        _isChainValid = isChainValid;
        _isLoading = false;
      });
    }
  }

  List<ServiceRecord> get _filteredRecords {
    if (_selectedFilter == 'Semua') return _records;
    return _records.where((r) => r.serviceType.toLowerCase() == _selectedFilter.toLowerCase()).toList();
  }

  List<ServicePlan> get _filteredPlans {
    if (_selectedPlanFilter == 'Semua') return _plans;
    return _plans
        .where((p) => p.status.toLowerCase() == _selectedPlanFilter.toLowerCase())
        .toList();
  }

  int get _plannedCount => _plans.where((p) => p.isPlanned).length;

  Future<void> _addNewRecord({int initialMode = 0}) async {
    final l10n = AppLocalizations.of(context);
    final vehicle = _selectedVehicle;
    if (vehicle == null || vehicle.id == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(l10n.noVehicleSelectedNotice),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }

    final result = await Navigator.push<AddServiceResultType>(
      context,
      MaterialPageRoute(
        builder: (_) => AddServicePage(
          initialVehicle: vehicle,
          initialMode: initialMode,
        ),
      ),
    );

    if (!mounted) return;
    await _loadRecords();
    if (result == AddServiceResultType.planCreated) {
      setState(() => _activeTab = 1);
    } else if (result == AddServiceResultType.serviceRecorded) {
      setState(() => _activeTab = 0);
    }
  }

  Future<void> _handleGeneratePdf(ServiceRecord rec) async {
    final recId = rec.id;
    if (recId == null) return;

    if (!rec.isCompleted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Hanya catatan servis berstatus Selesai yang dapat dibuatkan sertifikat PDF Blockchain.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }

    if (_docCache.containsKey(recId)) {
      _showCertificateDetailsDialog(_docCache[recId]!, rec);
      return;
    }

    final vehicle = _selectedVehicle;
    if (vehicle == null) return;

    setState(() {
      _generatingIds.add(recId);
    });

    final userId = UserRepository.instance.currentUser?.id ?? 1;
    ServiceRecord targetRecord = rec;
    int resolvedServerVehicleId;

    try {
      // Pastikan catatan servis dan kendaraan sudah tersinkron ke PostgreSQL
      // sebelum meminta sertifikat PDF Blockchain agar tidak terjadi "Data servis tidak ditemukan".
      targetRecord = await _dbHelper.ensureServiceRecordSynced(
        rec,
        vehicle: vehicle,
        userId: userId,
      );
      resolvedServerVehicleId = await _dbHelper.ensureVehicleServerId(
        vehicle,
        userId: userId,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _generatingIds.remove(recId);
        });
        final cleanError = e
            .toString()
            .replaceFirst(RegExp(r'^Exception:\s*'), '')
            .replaceFirst(RegExp(r'^StateError:\s*'), '');
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('Gagal menyinkronkan catatan servis ke server: $cleanError'),
              behavior: SnackBarBehavior.floating,
              action: SnackBarAction(
                label: 'Ulangi',
                onPressed: () => _handleGeneratePdf(rec),
              ),
            ),
          );
      }
      return;
    }

    var response = await BlockchainDocumentService.instance.generatePdfDocument(
      serviceRecordId: targetRecord.serverId ?? recId,
      localServiceRecordId: recId,
      recordHash: targetRecord.hash,
      vehicleId: resolvedServerVehicleId,
      userId: userId,
    );

    // Jika server mengembalikan 404 (misalnya serverId lama tidak ada di PostgreSQL), paksa sinkron ulang sekali.
    if (!response.isSuccess && response.statusCode == 404) {
      try {
        targetRecord = await _dbHelper.ensureServiceRecordSynced(
          targetRecord,
          vehicle: vehicle,
          userId: userId,
          forceResync: true,
        );
        resolvedServerVehicleId = await _dbHelper.ensureVehicleServerId(
          vehicle,
          userId: userId,
        );
        response = await BlockchainDocumentService.instance.generatePdfDocument(
          serviceRecordId: targetRecord.serverId ?? recId,
          localServiceRecordId: recId,
          recordHash: targetRecord.hash,
          vehicleId: resolvedServerVehicleId,
          userId: userId,
        );
      } catch (_) {}
    }

    if (mounted) {
      setState(() {
        _generatingIds.remove(recId);
      });

      if (response.isSuccess && response.data != null) {
        final doc = response.data!;
        setState(() {
          _docCache[recId] = doc;
          final idx = _records.indexWhere((r) => r.id == recId);
          if (idx >= 0) {
            _records[idx] = targetRecord;
          }
        });
        _showCertificateDetailsDialog(doc, targetRecord);
      } else {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(response.message ?? 'Gagal membuat dokumen PDF.'),
              behavior: SnackBarBehavior.floating,
              action: SnackBarAction(
                label: 'Ulangi',
                onPressed: () => _handleGeneratePdf(rec),
              ),
            ),
          );
      }
    }
  }

  void _showCertificateDetailsDialog(BlockchainDocument doc, ServiceRecord rec) {
    final l10n = AppLocalizations.of(context);
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.verified_user_rounded, color: AppTheme.primary, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.certificateDialogTitle,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    rec.title,
                    style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: doc.isVerified
                      ? AppTheme.success.withValues(alpha: 0.12)
                      : (doc.isFailed
                          ? AppTheme.danger.withValues(alpha: 0.12)
                          : const Color(0xFFFEF3C7)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      doc.isVerified
                          ? Icons.check_circle_rounded
                          : (doc.isFailed ? Icons.error_rounded : Icons.pending_rounded),
                      size: 16,
                      color: doc.isVerified
                          ? AppTheme.success
                          : (doc.isFailed ? AppTheme.danger : const Color(0xFFB45309)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        doc.isVerified
                            ? l10n.verifiedStatus
                            : (doc.isFailed ? l10n.failedStatus : l10n.pendingStatus),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: doc.isVerified
                              ? AppTheme.success
                              : (doc.isFailed ? AppTheme.danger : const Color(0xFFB45309)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                l10n.documentIdLabel,
                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 3),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.background,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        doc.documentId,
                        style: const TextStyle(fontSize: 11, fontFamily: 'monospace', fontWeight: FontWeight.w600),
                      ),
                    ),
                    InkWell(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: doc.documentId));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(l10n.copySuccessNotice), duration: const Duration(seconds: 1)),
                        );
                      },
                      child: const Icon(Icons.copy_rounded, size: 16, color: AppTheme.primary),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                l10n.documentHashLabel,
                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 3),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.background,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        doc.documentHash,
                        style: const TextStyle(fontSize: 10, fontFamily: 'monospace', color: AppTheme.textPrimary),
                      ),
                    ),
                    InkWell(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: doc.documentHash));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(l10n.copySuccessNotice), duration: const Duration(seconds: 1)),
                        );
                      },
                      child: const Icon(Icons.copy_rounded, size: 16, color: AppTheme.primary),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Jaringan:', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                  Text(doc.networkName, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                ],
              ),
              if (doc.transactionHash != null) ...[
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Tx Hash:', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                    Text(
                      '${doc.transactionHash!.substring(0, 10)}...',
                      style: const TextStyle(fontSize: 11, fontFamily: 'monospace', fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        actions: [
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              side: const BorderSide(color: AppTheme.primary),
            ),
            icon: const Icon(Icons.open_in_browser_rounded, size: 16),
            label: Text(l10n.verifyBlockchain, style: const TextStyle(fontSize: 12)),
            onPressed: () async {
              final uri = Uri.parse(doc.verificationUrl);
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            },
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.primary,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
            label: Text(l10n.viewPdf, style: const TextStyle(fontSize: 12)),
            onPressed: () async {
              final uri = Uri.parse(doc.pdfUrl);
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            },
          ),
        ],
      ),
    );
  }

  void _openVerificationDialog() {
    final l10n = AppLocalizations.of(context);
    final ctrl = TextEditingController();
    bool isChecking = false;
    Map<String, dynamic>? resultData;
    String? errorText;

    showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(
            l10n.verifyServiceDocDialogTitle,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: ctrl,
                  decoration: InputDecoration(
                    labelText: l10n.documentIdLabel,
                    hintText: l10n.verifyInputHint,
                    errorText: errorText,
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.paste_rounded, size: 18),
                      onPressed: () async {
                        final data = await Clipboard.getData('text/plain');
                        if (data?.text != null) {
                          ctrl.text = data!.text!.trim();
                          setDlgState(() => errorText = null);
                        }
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (isChecking)
                  const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
                else if (resultData != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.background,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          resultData!['status_title'] as String? ?? 'Hasil Verifikasi',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          resultData!['status_description'] as String? ?? '',
                          style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
                    icon: const Icon(Icons.public_rounded, size: 16),
                    label: Text(l10n.verifyBlockchain),
                    onPressed: () async {
                      final url = BlockchainDocumentService.instance.getVerificationUrl(ctrl.text.trim());
                      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                    },
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: Text(l10n.cancel),
            ),
            if (!isChecking)
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: AppTheme.navy),
                onPressed: () async {
                  final text = ctrl.text.trim();
                  if (text.isEmpty) {
                    setDlgState(() => errorText = 'ID Dokumen wajib diisi');
                    return;
                  }
                  setDlgState(() {
                    isChecking = true;
                    errorText = null;
                  });

                  final res = await BlockchainDocumentService.instance.verifyDocument(documentId: text);

                  setDlgState(() {
                    isChecking = false;
                    if (res.isSuccess && res.data != null) {
                      resultData = res.data;
                    } else {
                      errorText = res.message ?? l10n.documentNotFoundNotice;
                    }
                  });
                },
                child: Text(l10n.checkIntegrityBtn),
              ),
          ],
        ),
      ),
    );
  }

  String _monthName(int m) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
    return months[m - 1];
  }

  VehicleRecommendationItem? _parseAiDetail(ServicePlan plan) {
    if (plan.aiDetail.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(plan.aiDetail);
      if (decoded is Map) {
        return VehicleRecommendationItem.fromMap(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (_) {}
    return null;
  }

  void _showPlanDetailModal(ServicePlan plan) {
    final detail = _parseAiDetail(plan);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        builder: (_, scrollCtrl) => ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 28),
          children: [
            Center(
              child: Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${plan.category}${plan.subCategory != null && plan.subCategory!.isNotEmpty ? " • ${plan.subCategory}" : ""}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${plan.brand} — ${plan.productName}',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                _planStatusBadge(plan.status),
              ],
            ),
            const SizedBox(height: 14),
            _planDetailItem('Spesifikasi Produk', plan.specifications),
            if (detail != null) ...[
              _planDetailItem(
                'Kesesuaian Kendaraan',
                detail.vehicleCompatibility,
              ),
              _planDetailItem(
                'Alasan Direkomendasikan',
                detail.recommendationReason.isNotEmpty
                    ? detail.recommendationReason
                    : plan.selectionReason,
              ),
              if (detail.pros.isNotEmpty) ...[
                const Text(
                  'Kelebihan',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.success,
                  ),
                ),
                const SizedBox(height: 4),
                ...detail.pros.map((p) => Text('• $p', style: const TextStyle(fontSize: 12))),
                const SizedBox(height: 10),
              ],
              if (detail.cons.isNotEmpty) ...[
                const Text(
                  'Kekurangan / Catatan',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFB45309),
                  ),
                ),
                const SizedBox(height: 4),
                ...detail.cons.map((c) => Text('• $c', style: const TextStyle(fontSize: 12))),
                const SizedBox(height: 10),
              ],
              if (detail.uncertaintyNote.isNotEmpty)
                _planDetailItem('Catatan Verifikasi', detail.uncertaintyNote),
            ] else if (plan.selectionReason.isNotEmpty)
              _planDetailItem('Alasan Pemilihan', plan.selectionReason),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Tutup'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _planDetailItem(String label, String value) {
    if (value.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppTheme.textPrimary,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showCompletePlanDialog(ServicePlan plan) async {
    final vehicle = _selectedVehicle;
    if (vehicle == null) return;

    final now = DateTime.now();
    DateTime selectedDate = now;
    String formattedDate =
        '${selectedDate.day} ${_monthName(selectedDate.month)} ${selectedDate.year}';

    final titleCtrl = TextEditingController(
      text: 'Penggantian ${plan.category}: ${plan.brand} ${plan.productName}',
    );
    final dateCtrl = TextEditingController(text: formattedDate);
    final workshopCtrl = TextEditingController(text: 'AutoCare Bengkel');
    final mileageCtrl = TextEditingController(text: '${vehicle.mileage}');
    final costCtrl = TextEditingController(text: '0');
    final notesCtrl = TextEditingController(
      text: 'Dari Rencana Servis AI (${plan.category}): ${plan.brand} ${plan.productName}',
    );
    String? titleError;
    bool isSubmitting = false;

    final completed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text(
            'Selesaikan Rencana Servis',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Isi informasi servis aktual untuk mencatatnya ke Riwayat Servis & Blockchain:',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: titleCtrl,
                  decoration: InputDecoration(
                    labelText: 'Nama Pekerjaan / Servis',
                    errorText: titleError,
                  ),
                  onChanged: (_) {
                    if (titleError != null) {
                      setDlgState(() => titleError = null);
                    }
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: dateCtrl,
                  readOnly: true,
                  decoration: const InputDecoration(
                    labelText: 'Tanggal Servis Aktual',
                    suffixIcon: Icon(Icons.calendar_today_rounded, size: 18),
                  ),
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: selectedDate,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null) {
                      selectedDate = picked;
                      formattedDate =
                          '${picked.day} ${_monthName(picked.month)} ${picked.year}';
                      dateCtrl.text = formattedDate;
                    }
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: mileageCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Odometer Saat Servis (km)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: costCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Biaya Servis Aktual',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: workshopCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Bengkel / Tempat Servis',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notesCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Catatan Tambahan',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.pop(dialogCtx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.success),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      if (titleCtrl.text.trim().isEmpty) {
                        setDlgState(() => titleError = 'Nama servis wajib diisi.');
                        return;
                      }
                      setDlgState(() => isSubmitting = true);
                      try {
                        final mileageDigits = mileageCtrl.text
                            .replaceAll(RegExp(r'[^0-9]'), '');
                        final costDigits = costCtrl.text
                            .replaceAll(RegExp(r'[^0-9]'), '');
                        final mileage = int.tryParse(mileageDigits) ??
                            vehicle.mileage;
                        final cost = int.tryParse(costDigits) ?? 0;

                        await _dbHelper.completeServicePlan(
                          plan: plan,
                          vehicle: vehicle,
                          title: titleCtrl.text.trim(),
                          date: dateCtrl.text.trim(),
                          mileage: mileage < 0 ? vehicle.mileage : mileage,
                          cost: cost < 0 ? 0 : cost,
                          workshop: workshopCtrl.text.trim(),
                          notes: notesCtrl.text.trim(),
                        );

                        if (mileage > vehicle.mileage) {
                          vehicle.mileage = mileage;
                          vehicle.lastServiceDate = dateCtrl.text.trim();
                          await _repo.updateVehicle(vehicle);
                        }

                        if (dialogCtx.mounted) {
                          Navigator.pop(dialogCtx, true);
                        }
                      } catch (e) {
                        setDlgState(() {
                          isSubmitting = false;
                          titleError = e.toString();
                        });
                      }
                    },
              child: Text(isSubmitting ? 'Menyimpan...' : 'Simpan & Selesaikan'),
            ),
          ],
        ),
      ),
    );

    if (completed == true && mounted) {
      await _loadRecords();
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'Rencana servis selesai dan dicatat ke Riwayat Servis & Blockchain.',
              ),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    }
  }

  Future<void> _confirmCancelPlan(ServicePlan plan) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Batalkan Rencana Servis?',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        content: Text(
          'Rencana "${plan.brand} ${plan.productName}" akan ditandai sebagai Dibatalkan dan tidak akan masuk ke Riwayat Servis.',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Kembali'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Batalkan Rencana'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await _dbHelper.cancelServicePlan(plan);
      await _loadRecords();
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Rencana servis ditandai sebagai Dibatalkan.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final vehicle = _selectedVehicle;
    final allVehicles = _repo.vehicles;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: Text(
          l10n.serviceHistoryTitle,
          style: const TextStyle(
            color: AppTheme.textPrimary,
            fontWeight: FontWeight.w800,
            fontSize: 18,
          ),
        ),
        actions: [
          IconButton(
            tooltip: l10n.verifyServiceDocDialogTitle,
            icon: const Icon(Icons.verified_outlined, color: AppTheme.navy),
            onPressed: _openVerificationDialog,
          ),
          IconButton(
            tooltip: l10n.addServiceRecordTooltip,
            icon: const Icon(Icons.add_circle_outline_rounded, color: AppTheme.primary),
            onPressed: _addNewRecord,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          children: [
            // Vehicle Header Pill
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE5EDF7)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.directions_car_rounded, color: AppTheme.primary, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          vehicle != null
                              ? '${vehicle.brand} ${vehicle.name} ${vehicle.year}'
                              : l10n.noVehicleTitle,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: AppTheme.textPrimary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          vehicle?.plate ?? l10n.addVehicleInMenuHint,
                          style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (vehicle != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: _isChainValid
                            ? AppTheme.success.withValues(alpha: 0.1)
                            : AppTheme.danger.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _isChainValid ? Icons.verified_rounded : Icons.warning_rounded,
                            size: 14,
                            color: _isChainValid ? AppTheme.success : AppTheme.danger,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _isChainValid ? l10n.blockchainValid : l10n.blockchainBroken,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: _isChainValid ? AppTheme.success : AppTheme.danger,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),

            if (allVehicles.length > 1) ...[
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: allVehicles.map((v) {
                    final isSelected = v.id == vehicle?.id;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text('${v.brand} ${v.name} (${v.plate})'),
                        selected: isSelected,
                        onSelected: (val) {
                          if (val && v.id != null) {
                            setState(() => _selectedVehicle = v);
                            _loadRecords();
                          }
                        },
                        selectedColor: AppTheme.navy,
                        labelStyle: TextStyle(
                          color: isSelected ? Colors.white : AppTheme.textPrimary,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                        backgroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],

            const SizedBox(height: 16),

            // Segmented Tabs: Riwayat Servis (Blockchain) | Rencana Servis
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE5EDF7)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _sectionTabButton(
                      index: 0,
                      label: 'Riwayat Servis (${_records.length})',
                    ),
                  ),
                  Expanded(
                    child: _sectionTabButton(
                      index: 1,
                      label: _plannedCount > 0
                          ? 'Rencana Servis ($_plannedCount)'
                          : 'Rencana Servis',
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            if (_activeTab == 0) ...[
              // Chips Filter Riwayat Servis
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: ['Semua', 'Servis', 'Penggantian', 'Pemeriksaan', 'Lainnya'].map((chip) {
                    final isSelected = _selectedFilter == chip;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(l10n.translateCategory(chip)),
                        selected: isSelected,
                        onSelected: (val) {
                          setState(() => _selectedFilter = chip);
                        },
                        labelStyle: TextStyle(
                          color: isSelected ? Colors.white : AppTheme.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                        selectedColor: AppTheme.primary,
                        backgroundColor: Colors.white,
                        side: BorderSide(
                          color: isSelected ? AppTheme.primary : const Color(0xFFE2E9F3),
                        ),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 16),
              if (_isLoading)
                const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
              else if (vehicle == null)
                _buildNoVehiclePlaceholder(l10n)
              else if (_filteredRecords.isEmpty)
                Container(
                  padding: const EdgeInsets.all(28),
                  alignment: Alignment.center,
                  child: Column(
                    children: [
                      const Icon(Icons.receipt_long_outlined, size: 48, color: AppTheme.textSecondary),
                      const SizedBox(height: 12),
                      Text(
                        '${l10n.noServiceHistoryTitle} (${vehicle.brand} ${vehicle.name})',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        l10n.noServiceHistoryDesc,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
                        onPressed: () => _addNewRecord(initialMode: 0),
                        icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                        label: const Text('Cari Rekomendasi AI / Tambah Servis'),
                      ),
                    ],
                  ),
                )
              else
                ..._filteredRecords.map((rec) => _buildRecordCard(rec, l10n)),
            ] else ...[
              // Chips Filter Rencana Servis
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    'Semua',
                    ServicePlanStatus.planned,
                    ServicePlanStatus.completed,
                    ServicePlanStatus.cancelled,
                  ].map((statusChip) {
                    final isSelected = _selectedPlanFilter == statusChip;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(statusChip),
                        selected: isSelected,
                        onSelected: (_) {
                          setState(() => _selectedPlanFilter = statusChip);
                        },
                        labelStyle: TextStyle(
                          color: isSelected ? Colors.white : AppTheme.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                        selectedColor: AppTheme.primary,
                        backgroundColor: Colors.white,
                        side: BorderSide(
                          color: isSelected ? AppTheme.primary : const Color(0xFFE2E9F3),
                        ),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 16),
              if (_isLoading)
                const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
              else if (vehicle == null)
                _buildNoVehiclePlaceholder(l10n)
              else if (_filteredPlans.isEmpty)
                Container(
                  padding: const EdgeInsets.all(28),
                  alignment: Alignment.center,
                  child: Column(
                    children: [
                      const Icon(Icons.event_note_outlined, size: 48, color: AppTheme.textSecondary),
                      const SizedBox(height: 12),
                      Text(
                        'Belum Ada Rencana Servis (${vehicle.brand} ${vehicle.name})',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Gunakan AI Vehicle Recommendation di halaman Tambah Catatan Servis untuk memilih komponen dan menyimpannya sebagai Rencana Servis.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
                        onPressed: () => _addNewRecord(initialMode: 0),
                        icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                        label: const Text('Buka AI Vehicle Recommendation'),
                      ),
                    ],
                  ),
                )
              else ...[
                ..._filteredPlans.map(_buildPlanCard),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.primary,
                    side: const BorderSide(color: AppTheme.primary),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () => _addNewRecord(initialMode: 0),
                  icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                  label: const Text(
                    'Tambah Rencana via AI Recommendation',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _sectionTabButton({required int index, required String label}) {
    final selected = _activeTab == index;
    return InkWell(
      onTap: () => setState(() => _activeTab = index),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppTheme.navy : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildNoVehiclePlaceholder(AppLocalizations l10n) {
    return Container(
      padding: const EdgeInsets.all(32),
      alignment: Alignment.center,
      child: Column(
        children: [
          const Icon(Icons.directions_car_outlined, size: 48, color: AppTheme.textSecondary),
          const SizedBox(height: 12),
          Text(
            l10n.noVehicleTitle,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AppTheme.textPrimary),
          ),
          const SizedBox(height: 6),
          Text(
            l10n.noVehicleDesc,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _planStatusBadge(String status) {
    Color bg;
    Color fg;
    if (status == ServicePlanStatus.completed) {
      bg = AppTheme.success.withValues(alpha: 0.12);
      fg = AppTheme.success;
    } else if (status == ServicePlanStatus.cancelled) {
      bg = AppTheme.danger.withValues(alpha: 0.12);
      fg = AppTheme.danger;
    } else {
      bg = const Color(0xFFFEF3C7);
      fg = const Color(0xFFB45309);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        status,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  Widget _buildPlanCard(ServicePlan plan) {
    final createdShort = plan.createdAt.length >= 10
        ? plan.createdAt.substring(0, 10)
        : plan.createdAt;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE8EDF5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.auto_awesome_rounded, color: AppTheme.primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${plan.category}${plan.subCategory != null && plan.subCategory!.isNotEmpty ? " • ${plan.subCategory}" : ""} • $createdShort',
                      style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${plan.brand} — ${plan.productName}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    if (plan.specifications.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        plan.specifications,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _planStatusBadge(plan.status),
            ],
          ),
          if (plan.selectionReason.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.background,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                plan.selectionReason,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: AppTheme.textPrimary),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton.icon(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                ),
                onPressed: () => _showPlanDetailModal(plan),
                icon: const Icon(Icons.info_outline_rounded, size: 15),
                label: const Text('Detail AI', style: TextStyle(fontSize: 11.5)),
              ),
              const Spacer(),
              if (plan.isPlanned) ...[
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.danger,
                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => _confirmCancelPlan(plan),
                  child: const Text('Batalkan', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.success,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => _showCompletePlanDialog(plan),
                  icon: const Icon(Icons.check_rounded, size: 15),
                  label: const Text('Selesai', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
              ] else if (plan.isCompleted)
                TextButton.icon(
                  onPressed: () => setState(() => _activeTab = 0),
                  icon: const Icon(Icons.history_rounded, size: 15, color: AppTheme.success),
                  label: const Text(
                    'Lihat di Riwayat Servis',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.success),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRecordCard(ServiceRecord rec, AppLocalizations l10n) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE8EDF5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.build_rounded, color: AppTheme.primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rec.date,
                      style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.translateReminderTitle(rec.title),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_formatNumber(rec.mileage)} km • ${rec.workshop}',
                      style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.success.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  l10n.translateVehicleStatus(rec.status),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.success,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Hash Info Bar (Blockchain verification)
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppTheme.background,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                const Icon(Icons.lock_clock_outlined, size: 14, color: AppTheme.textSecondary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'SHA-256: ${rec.hash.length >= 16 ? rec.hash.substring(0, 16) : rec.hash}...',
                    style: const TextStyle(
                      fontSize: 9,
                      fontFamily: 'monospace',
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
                Text(
                  rec.cost > 0 ? CurrencyService.instance.format(rec.cost) : '',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Blockchain Certificate Actions
          Row(
            children: [
              if (_generatingIds.contains(rec.id))
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppTheme.background,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Memproses Sertifikat PDF...',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                      side: BorderSide(
                        color: _docCache.containsKey(rec.id) ? AppTheme.success : AppTheme.primary,
                      ),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: Icon(
                      _docCache.containsKey(rec.id)
                          ? Icons.verified_rounded
                          : Icons.picture_as_pdf_outlined,
                      size: 15,
                      color: _docCache.containsKey(rec.id) ? AppTheme.success : AppTheme.primary,
                    ),
                    label: Text(
                      _docCache.containsKey(rec.id)
                          ? 'Sertifikat Blockchain'
                          : l10n.generatePdfCertificate,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _docCache.containsKey(rec.id) ? AppTheme.success : AppTheme.primary,
                      ),
                    ),
                    onPressed: () => _handleGeneratePdf(rec),
                  ),
                ),
                if (_docCache.containsKey(rec.id)) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: l10n.viewPdf,
                    style: IconButton.styleFrom(
                      backgroundColor: AppTheme.background,
                      padding: const EdgeInsets.all(8),
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16, color: AppTheme.navy),
                    onPressed: () async {
                      final url = _docCache[rec.id]!.pdfUrl;
                      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                    },
                  ),
                  IconButton(
                    tooltip: l10n.verifyBlockchain,
                    style: IconButton.styleFrom(
                      backgroundColor: AppTheme.background,
                      padding: const EdgeInsets.all(8),
                    ),
                    icon: const Icon(Icons.qr_code_2_rounded, size: 16, color: AppTheme.primary),
                    onPressed: () async {
                      final url = _docCache[rec.id]!.verificationUrl;
                      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                    },
                  ),
                ],
              ],
            ],
          ),
        ],
      ),
    );
  }

  String _formatNumber(int n) {
    return n.toString().replaceAllMapped(
          RegExp(r'\B(?=(\d{3})+(?!\d))'),
          (_) => '.',
        );
  }
}
