import 'package:flutter/material.dart';

import '../database/database_helper.dart';
import '../localization/app_localizations.dart';
import '../models/ai_recommendation.dart';
import '../models/service_plan.dart';
import '../models/service_record.dart';
import '../models/vehicle.dart';
import '../repositories/user_repository.dart';
import '../repositories/vehicle_repository.dart';
import '../services/ai_service.dart';
import '../theme/app_theme.dart';
import '../widgets/vehicle_form_dialog.dart';

enum AddServiceResultType {
  none,
  planCreated,
  serviceRecorded,
}

class AddServicePage extends StatefulWidget {
  const AddServicePage({
    super.key,
    this.initialVehicle,
    this.initialMode = 0,
  });

  final Vehicle? initialVehicle;

  /// 0 = AI Vehicle Recommendation (Rencana Servis)
  /// 1 = Catat Servis Selesai (Blockchain)
  final int initialMode;

  @override
  State<AddServicePage> createState() => _AddServicePageState();
}

class _AddServicePageState extends State<AddServicePage> {
  final DatabaseHelper _dbHelper = DatabaseHelper.instance;
  final VehicleRepository _vehicleRepo = VehicleRepository.instance;

  late int _activeMode;
  Vehicle? _selectedVehicle;

  // === AI VEHICLE RECOMMENDATION STATE ===
  String _selectedCategory = AiRecommendationPresets.categories.first.name;
  late String _selectedSubCategory;
  String _selectedGoal = 'Perawatan Standar';
  static const List<String> _goalPresets = [
    'Perawatan Standar',
    'Peningkatan Performa / Modifikasi Aman',
  ];

  bool _isLoadingAi = false;
  String? _aiError;
  VehicleRecommendationResult? _recommendationResult;
  int? _selectedRecommendationIndex;
  bool _isSavingPlan = false;

  // === COMPLETED SERVICE RECORD (BLOCKCHAIN) STATE ===
  final _serviceFormKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _dateController = TextEditingController();
  final _workshopController = TextEditingController(text: 'AutoCare Bengkel');
  final _mileageController = TextEditingController();
  final _costController = TextEditingController(text: '500000');
  final _notesController = TextEditingController();
  DateTime _selectedServiceDate = DateTime.now();
  String _serviceCategory = 'Servis';
  bool _isSavingRecord = false;

  @override
  void initState() {
    super.initState();
    _activeMode = widget.initialMode;
    _selectedSubCategory =
        AiRecommendationPresets.subOptionsFor(_selectedCategory).first;
    _dateController.text =
        '${_selectedServiceDate.day} ${_monthName(_selectedServiceDate.month)} ${_selectedServiceDate.year}';
    _selectedVehicle = widget.initialVehicle ??
        _vehicleRepo.primaryVehicle ??
        (_vehicleRepo.vehicles.isNotEmpty ? _vehicleRepo.vehicles.first : null);
    _syncMileageField();
    if (_vehicleRepo.vehicles.isEmpty) {
      _loadVehicles();
    }
  }

  Future<void> _loadVehicles() async {
    await _vehicleRepo.loadVehicles(
      userId: UserRepository.instance.currentUser?.id,
    );
    if (!mounted) return;
    setState(() {
      _selectedVehicle ??= _vehicleRepo.primaryVehicle ??
          (_vehicleRepo.vehicles.isNotEmpty
              ? _vehicleRepo.vehicles.first
              : null);
      _syncMileageField();
    });
  }

  void _syncMileageField() {
    if (_selectedVehicle != null) {
      _mileageController.text = '${_selectedVehicle!.mileage}';
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _dateController.dispose();
    _workshopController.dispose();
    _mileageController.dispose();
    _costController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _editSelectedVehicleSpecs() async {
    final current = _selectedVehicle;
    if (current == null) return;

    final updated = await showDialog<Vehicle>(
      context: context,
      barrierDismissible: false,
      builder: (_) => VehicleFormDialog(vehicle: current),
    );
    if (!mounted || updated == null) return;

    final ok = await _vehicleRepo.updateVehicle(updated);
    if (!mounted) return;

    if (ok) {
      final refreshed = _vehicleRepo.vehicles.where((v) => v.id == current.id);
      setState(() {
        _selectedVehicle = refreshed.isNotEmpty ? refreshed.first : updated;
        _syncMileageField();
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Spesifikasi kendaraan berhasil diperbarui.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  Future<void> _requestAiRecommendation() async {
    final vehicle = _selectedVehicle;
    if (vehicle == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Pilih kendaraan terlebih dahulu.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }

    setState(() {
      _isLoadingAi = true;
      _aiError = null;
      _recommendationResult = null;
      _selectedRecommendationIndex = null;
    });

    try {
      final result = await AiService.instance.getVehicleRecommendations(
        vehicle: vehicle,
        category: _selectedCategory,
        subCategory: _selectedSubCategory,
        goalPreset: _selectedGoal,
      );
      if (!mounted) return;
      setState(() {
        _isLoadingAi = false;
        _recommendationResult = result;
        _selectedRecommendationIndex = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingAi = false;
        _aiError = e.toString();
      });
    }
  }

  Future<void> _saveSelectedAsServicePlan() async {
    final vehicle = _selectedVehicle;
    final result = _recommendationResult;
    final index = _selectedRecommendationIndex;
    if (vehicle == null ||
        vehicle.id == null ||
        result == null ||
        index == null ||
        index < 0 ||
        index >= result.items.length) {
      return;
    }

    final item = result.items[index];

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Simpan Rencana Servis?',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Produk berikut akan disimpan sebagai Rencana Servis dengan status awal "Direncanakan" (belum tercatat sebagai servis selesai atau sertifikat Blockchain):',
              style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            _dialogInfoRow('Kendaraan', '${vehicle.brand} ${vehicle.name} (${vehicle.plate})'),
            _dialogInfoRow('Kategori', '$_selectedCategory ($_selectedSubCategory)'),
            _dialogInfoRow('Produk', '${item.brand} — ${item.productName}'),
            _dialogInfoRow('Status Awal', ServicePlanStatus.planned),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Simpan Rencana'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isSavingPlan = true);
    try {
      final userId = UserRepository.instance.currentUser?.id ?? 1;
      final plan = ServicePlan(
        userId: userId,
        vehicleId: vehicle.id!,
        serverVehicleId: vehicle.serverId,
        category: _selectedCategory,
        subCategory: _selectedSubCategory,
        productName: item.productName,
        brand: item.brand,
        specifications: item.specifications,
        aiDetail: item.toReadableDetailJson(),
        selectionReason: item.recommendationReason,
        status: ServicePlanStatus.planned,
      );

      await _dbHelper.addServicePlan(plan, vehicle: vehicle);
      if (!mounted) return;

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Rencana servis berhasil disimpan dengan status Direncanakan.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      Navigator.pop(context, AddServiceResultType.planCreated);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Gagal menyimpan rencana servis: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _isSavingPlan = false);
      }
    }
  }

  Future<void> _saveCompletedServiceRecord() async {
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

    if (!_serviceFormKey.currentState!.validate()) return;

    setState(() => _isSavingRecord = true);
    try {
      final lastRecords =
          await _dbHelper.getServiceRecords(vehicleId: vehicle.id);
      final prevHash = lastRecords.isNotEmpty
          ? lastRecords.first.hash
          : ServiceRecord.genesisHash;

      final now = DateTime.now();
      final dateStr = _dateController.text.trim().isNotEmpty
          ? _dateController.text.trim()
          : '${now.day} ${_monthName(now.month)} ${now.year}';
      final mileageDigits =
          _mileageController.text.replaceAll(RegExp(r'[^0-9]'), '');
      final costDigits =
          _costController.text.replaceAll(RegExp(r'[^0-9]'), '');
      final inputMileage = int.tryParse(mileageDigits);
      final mileage = (inputMileage != null && inputMileage >= 0)
          ? inputMileage
          : vehicle.mileage;
      final cost = int.tryParse(costDigits) ?? 0;
      final userId = UserRepository.instance.currentUser?.id ?? 1;

      final newRec = ServiceRecord(
        userId: userId,
        vehicleId: vehicle.id!,
        title: _titleController.text.trim(),
        serviceType: _serviceCategory,
        date: dateStr,
        mileage: mileage,
        workshop: _workshopController.text.trim().isEmpty
            ? 'Bengkel'
            : _workshopController.text.trim(),
        cost: cost,
        notes: _notesController.text.trim(),
        status: 'Selesai',
        prevHash: prevHash,
        timestamp: now.toIso8601String(),
      );

      final insertedId = await _dbHelper.addServiceRecord(
        newRec,
        vehicle: vehicle,
        userId: userId,
      );
      if (insertedId <= 0) {
        throw Exception('Gagal menyimpan catatan servis ke database.');
      }

      if (mileage > vehicle.mileage) {
        vehicle.mileage = mileage;
        vehicle.lastServiceDate = dateStr;
        await _vehicleRepo.updateVehicle(vehicle);
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(l10n.serviceRecordSavedSuccess),
            behavior: SnackBarBehavior.floating,
          ),
        );
      Navigator.pop(context, AddServiceResultType.serviceRecorded);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Gagal menyimpan catatan servis: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _isSavingRecord = false);
      }
    }
  }

  String _monthName(int m) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'Mei',
      'Jun',
      'Jul',
      'Agu',
      'Sep',
      'Okt',
      'Nov',
      'Des',
    ];
    return months[m - 1];
  }

  @override
  Widget build(BuildContext context) {
    final vehicles = _vehicleRepo.vehicles;
    final vehicle = _selectedVehicle;

    // ==========================================
    // HALAMAN TAMBAH SERVIS & REKOMENDASI AI - PENGATURAN WARNA
    // ==========================================
    // Ganti nilai warna di bawah ini (atau di lib/theme/app_theme.dart)
    // untuk mengubah warna background, AppBar, tab mode, card, dan tombol simpan.
    return Scaffold(
      // WARNA BACKGROUND HALAMAN TAMBAH SERVIS
      backgroundColor: AppTheme.background,
      // WARNA APPBAR HALAMAN TAMBAH SERVIS
      appBar: AppBar(
        title: const Text(
          'Tambah Catatan Servis',
          style: TextStyle(
            // WARNA TEKS JUDUL APPBAR TAMBAH SERVIS
            color: AppTheme.textPrimary,
            fontWeight: FontWeight.w800,
            fontSize: 18,
          ),
        ),
      ),
      body: SafeArea(
        child: vehicles.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.directions_car_outlined,
                        size: 52,
                        color: AppTheme.textSecondary,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Belum Ada Kendaraan Terdaftar',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Tambahkan kendaraan terlebih dahulu di menu Kendaraan agar dapat menggunakan AI Vehicle Recommendation dan mencatat servis.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  _buildVehicleSelectorCard(vehicles, vehicle),
                  const SizedBox(height: 14),
                  _buildModeToggle(),
                  const SizedBox(height: 16),
                  if (_activeMode == 0)
                    _buildAiRecommendationSection(vehicle!)
                  else
                    _buildCompletedServiceForm(vehicle!),
                ],
              ),
      ),
    );
  }

  // WARNA CARD PEMILIH KENDARAAN & CHIP SPESIFIKASI (TAMBAH SERVIS)
  Widget _buildVehicleSelectorCard(List<Vehicle> vehicles, Vehicle? vehicle) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE5EDF7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.directions_car_rounded,
                  color: AppTheme.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Kendaraan Dipilih',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              TextButton.icon(
                style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _editSelectedVehicleSpecs,
                icon: const Icon(Icons.tune_rounded, size: 16),
                label: const Text('Lengkapi Spek', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Builder(
            builder: (context) {
              final validVehicles =
                  vehicles.where((v) => v.id != null).toList();
              final validSelectedId = (vehicle?.id != null &&
                      validVehicles.any((v) => v.id == vehicle!.id))
                  ? vehicle!.id
                  : (validVehicles.isNotEmpty ? validVehicles.first.id : null);
              return DropdownButtonFormField<int>(
                key: ValueKey('veh_${validSelectedId}_${validVehicles.length}'),
                initialValue: validSelectedId,
                isExpanded: true,
                decoration: InputDecoration(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Color(0xFFE2E9F3)),
                  ),
                  filled: true,
                  fillColor: AppTheme.background,
                ),
                selectedItemBuilder: (context) => validVehicles
                    .map(
                      (v) => Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '${v.brand} ${v.name} ${v.year} (${v.plate})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                    )
                    .toList(),
                items: validVehicles
                    .map(
                      (v) => DropdownMenuItem<int>(
                        value: v.id,
                        child: Text(
                          '${v.brand} ${v.name} ${v.year} (${v.plate})',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (selectedId) {
                  if (selectedId == null) return;
                  final match = vehicles.where((v) => v.id == selectedId);
                  if (match.isNotEmpty) {
                    setState(() {
                      _selectedVehicle = match.first;
                      _recommendationResult = null;
                      _selectedRecommendationIndex = null;
                      _aiError = null;
                      _syncMileageField();
                    });
                  }
                },
              );
            },
          ),
          if (vehicle != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _specChip('Merek', vehicle.brand),
                _specChip('Model', vehicle.name),
                _specChip('Tahun', '${vehicle.year}'),
                _specChip(
                  'Jenis',
                  vehicle.vehicleType?.trim().isNotEmpty == true
                      ? vehicle.vehicleType!
                      : 'Belum diisi',
                  isMissing: vehicle.vehicleType == null ||
                      vehicle.vehicleType!.trim().isEmpty,
                ),
                _specChip(
                  'Mesin',
                  vehicle.engineSpec?.trim().isNotEmpty == true
                      ? vehicle.engineSpec!
                      : 'Belum diisi',
                  isMissing: vehicle.engineSpec == null ||
                      vehicle.engineSpec!.trim().isEmpty,
                ),
                _specChip('Odometer', '${vehicle.mileage} km'),
              ],
            ),
            if (!vehicle.hasCompleteRecommendationSpecs) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.info_outline_rounded,
                      color: Color(0xFFB45309),
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Jenis kendaraan atau spesifikasi mesin belum diisi. AI tidak akan mengarang spesifikasi dan akan membatasi rekomendasi berdasarkan data yang tersedia.',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _specChip(String label, String value, {bool isMissing = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isMissing ? const Color(0xFFFEF3C7) : AppTheme.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isMissing ? const Color(0xFFFCD34D) : const Color(0xFFE2E9F3),
        ),
      ),
      child: Text(
        '$label: $value',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: isMissing ? const Color(0xFF92400E) : AppTheme.textPrimary,
        ),
      ),
    );
  }

  // WARNA TAB MODE (AI REKOMENDASI / SERVIS SELESAI BLOCKCHAIN)
  Widget _buildModeToggle() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5EDF7)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _modeTabButton(
              index: 0,
              icon: Icons.auto_awesome_rounded,
              label: 'AI Rekomendasi',
            ),
          ),
          Expanded(
            child: _modeTabButton(
              index: 1,
              icon: Icons.verified_user_outlined,
              label: 'Servis Selesai (Blockchain)',
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeTabButton({
    required int index,
    required IconData icon,
    required String label,
  }) {
    final selected = _activeMode == index;
    return InkWell(
      onTap: () => setState(() => _activeMode = index),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected ? Colors.white : AppTheme.textSecondary,
            ),
            const SizedBox(width: 6),
            Flexible(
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
          ],
        ),
      ),
    );
  }

  // WARNA FORM AI VEHICLE RECOMMENDATION & TOMBOL ANALISIS AI
  Widget _buildAiRecommendationSection(Vehicle vehicle) {
    final subOptions = AiRecommendationPresets.subOptionsFor(_selectedCategory);
    final result = _recommendationResult;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE5EDF7)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.smart_toy_rounded,
                      color: AppTheme.primary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'AI Vehicle Recommendation',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Pilih kategori komponen untuk mendapatkan rekomendasi sesuai spesifikasi kendaraan Anda.',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Text(
                '1. Pilih Kategori Komponen',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: AiRecommendationPresets.categories.map((cat) {
                  final isSelected = _selectedCategory == cat.name;
                  return ChoiceChip(
                    label: Text(cat.name),
                    selected: isSelected,
                    onSelected: _isLoadingAi
                        ? null
                        : (val) {
                            if (val) {
                              setState(() {
                                _selectedCategory = cat.name;
                                _selectedSubCategory = cat.subOptions.first;
                              });
                            }
                          },
                    selectedColor: AppTheme.navy,
                    backgroundColor: AppTheme.background,
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: isSelected ? Colors.white : AppTheme.textPrimary,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  );
                }).toList(),
              ),
              if (subOptions.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  '2. Pilih Kebutuhan Spesifik',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  key: ValueKey('sub_$_selectedCategory'),
                  initialValue: subOptions.contains(_selectedSubCategory)
                      ? _selectedSubCategory
                      : subOptions.first,
                  isExpanded: true,
                  decoration: InputDecoration(
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFFE2E9F3)),
                    ),
                    filled: true,
                    fillColor: AppTheme.background,
                  ),
                  items: subOptions
                      .map(
                        (sub) => DropdownMenuItem<String>(
                          value: sub,
                          child: Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: _isLoadingAi
                      ? null
                      : (val) {
                          if (val != null) {
                            setState(() => _selectedSubCategory = val);
                          }
                        },
                ),
              ],
              const SizedBox(height: 14),
              const Text(
                '3. Tujuan Penggunaan',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _goalPresets.map((goal) {
                  final selected = _selectedGoal == goal;
                  return ChoiceChip(
                    label: Text(goal),
                    selected: selected,
                    onSelected: _isLoadingAi
                        ? null
                        : (val) {
                            if (val) setState(() => _selectedGoal = goal);
                          },
                    selectedColor: AppTheme.primary,
                    backgroundColor: AppTheme.background,
                    labelStyle: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: selected ? Colors.white : AppTheme.textPrimary,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _isLoadingAi ? null : _requestAiRecommendation,
                  icon: _isLoadingAi
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.auto_awesome_rounded, size: 18),
                  label: Text(
                    _isLoadingAi
                        ? 'AI Sedang Menganalisis Kendaraan...'
                        : 'Dapatkan Rekomendasi AI',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_aiError != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: AppTheme.danger,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Gagal Mendapatkan Rekomendasi AI',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: AppTheme.danger,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _aiError!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF991B1B),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 30),
                          foregroundColor: AppTheme.danger,
                        ),
                        onPressed: _isLoadingAi ? null : _requestAiRecommendation,
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text(
                          'Coba Lagi',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        if (result != null) ...[
          const SizedBox(height: 16),
          if (result.summary.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE5EDF7)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Ringkasan Analisis Kendaraan',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.navy,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    result.summary,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textPrimary,
                      height: 1.4,
                    ),
                  ),
                  if (result.needsMoreVehicleInfo &&
                      result.missingInfoNote.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFFDE68A)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            color: Color(0xFFB45309),
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  result.missingInfoNote,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF92400E),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                InkWell(
                                  onTap: _editSelectedVehicleSpecs,
                                  child: const Text(
                                    'Lengkapi Data Kendaraan →',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFFB45309),
                                      decoration: TextDecoration.underline,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 14),
          Text(
            'Pilih Salah Satu Rekomendasi (${result.items.length} Alternatif)',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          ...List.generate(result.items.length, (idx) {
            final item = result.items[idx];
            final isSelected = _selectedRecommendationIndex == idx;
            return _buildRecommendationCard(item, idx, isSelected);
          }),
          if (_selectedRecommendationIndex != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.navy,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _isSavingPlan ? null : _saveSelectedAsServicePlan,
                icon: _isSavingPlan
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.bookmark_add_rounded, size: 18),
                label: Text(
                  _isSavingPlan
                      ? 'Menyimpan Rencana...'
                      : 'Simpan sebagai Rencana Servis',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ] else if (result.items.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.touch_app_rounded, size: 16, color: AppTheme.primary),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Tap "Lihat Detail" untuk meninjau produk atau "Pilih Produk" untuk menyimpannya sebagai Rencana Servis.',
                      style: TextStyle(fontSize: 11.5, color: AppTheme.navy, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }

  // WARNA CARD ITEM HASIL REKOMENDASI AI (BORDER TERPILIH, BADGE & TOMBOL)
  Widget _buildRecommendationCard(
    VehicleRecommendationItem item,
    int index,
    bool isSelected,
  ) {
    return GestureDetector(
      onTap: () => setState(() => _selectedRecommendationIndex = index),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected ? AppTheme.primary : const Color(0xFFE5EDF7),
            width: isSelected ? 2 : 1,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: AppTheme.primary.withValues(alpha: 0.1),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  isSelected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: isSelected ? AppTheme.primary : AppTheme.textSecondary,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          item.brand,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.primary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.productName,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _recDetailBlock('Spesifikasi Produk', item.specifications),
            const SizedBox(height: 8),
            _recDetailBlock(
              'Kesesuaian dengan Kendaraan',
              item.vehicleCompatibility,
            ),
            const SizedBox(height: 8),
            _recDetailBlock(
              'Alasan Direkomendasikan',
              item.recommendationReason,
            ),
            if (item.pros.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text(
                'Kelebihan:',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.success,
                ),
              ),
              const SizedBox(height: 2),
              ...item.pros.map(
                (p) => Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    '• $p',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
            if (item.cons.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text(
                'Kekurangan / Catatan:',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFB45309),
                ),
              ),
              const SizedBox(height: 2),
              ...item.cons.map(
                (c) => Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    '• $c',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
            if (item.uncertaintyNote.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.verified_outlined,
                      size: 14,
                      color: AppTheme.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Catatan Verifikasi: ${item.uncertaintyNote}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  ),
                  onPressed: () => _showRecommendationDetailModal(item, index),
                  icon: const Icon(Icons.visibility_outlined, size: 16),
                  label: const Text('Lihat Detail', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 6),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    backgroundColor: isSelected
                        ? AppTheme.primary
                        : AppTheme.primary.withValues(alpha: 0.1),
                    foregroundColor: isSelected ? Colors.white : AppTheme.primary,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  ),
                  onPressed: () => setState(() => _selectedRecommendationIndex = index),
                  icon: Icon(
                    isSelected ? Icons.check_circle_rounded : Icons.touch_app_rounded,
                    size: 16,
                  ),
                  label: Text(
                    isSelected ? 'Dipilih' : 'Pilih Produk',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showRecommendationDetailModal(VehicleRecommendationItem item, int index) {
    final isSelected = _selectedRecommendationIndex == index;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.92,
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
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '${item.brand} • $_selectedCategory ($_selectedSubCategory)',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primary,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.productName,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 14),
            _recDetailBlock('Spesifikasi Produk', item.specifications),
            const SizedBox(height: 10),
            _recDetailBlock('Kesesuaian dengan Kendaraan', item.vehicleCompatibility),
            const SizedBox(height: 10),
            _recDetailBlock('Alasan Direkomendasikan', item.recommendationReason),
            if (item.pros.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text(
                'Kelebihan Produk',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.success,
                ),
              ),
              const SizedBox(height: 4),
              ...item.pros.map((p) => Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text('• $p', style: const TextStyle(fontSize: 12.5)),
                  )),
            ],
            if (item.cons.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text(
                'Kekurangan / Catatan',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFB45309),
                ),
              ),
              const SizedBox(height: 4),
              ...item.cons.map((c) => Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text('• $c', style: const TextStyle(fontSize: 12.5)),
                  )),
            ],
            if (item.uncertaintyNote.isNotEmpty) ...[
              const SizedBox(height: 12),
              _recDetailBlock('Catatan Ketidakpastian / Verifikasi', item.uncertaintyNote),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Kembali ke Rekomendasi'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () {
                      setState(() => _selectedRecommendationIndex = index);
                      Navigator.pop(ctx);
                    },
                    child: Text(isSelected ? 'Sudah Dipilih' : 'Pilih Produk Ini'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _recDetailBlock(String label, String value) {
    return Column(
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
            fontSize: 12,
            color: AppTheme.textPrimary,
            height: 1.35,
          ),
        ),
      ],
    );
  }

  // WARNA FORM CATAT SERVIS SELESAI (BLOCKCHAIN) & TOMBOL SIMPAN
  Widget _buildCompletedServiceForm(Vehicle vehicle) {
    final l10n = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE5EDF7)),
      ),
      child: Form(
        key: _serviceFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.success.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.verified_user_rounded,
                    color: AppTheme.success,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Catat Servis Aktual (Blockchain)',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Gunakan form ini jika servis sudah selesai dikerjakan dan siap di-hash ke Blockchain.',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _titleController,
              decoration: InputDecoration(
                labelText: l10n.serviceNameLabel,
                hintText: l10n.serviceNameHint,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              validator: (val) => (val == null || val.trim().isEmpty)
                  ? l10n.serviceNameRequiredError
                  : null,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('svc_cat_$_serviceCategory'),
              initialValue: _serviceCategory,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: l10n.serviceCategoryLabel,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              items: [
                DropdownMenuItem(
                  value: 'Servis',
                  child: Text(
                    l10n.translateCategory('Servis'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                DropdownMenuItem(
                  value: 'Penggantian',
                  child: Text(
                    l10n.translateCategory('Penggantian'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                DropdownMenuItem(
                  value: 'Pemeriksaan',
                  child: Text(
                    l10n.translateCategory('Pemeriksaan'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                DropdownMenuItem(
                  value: 'Lainnya',
                  child: Text(
                    l10n.translateCategory('Lainnya'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              onChanged: (val) {
                if (val != null) setState(() => _serviceCategory = val);
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _dateController,
              readOnly: true,
              decoration: InputDecoration(
                labelText: 'Tanggal Servis Aktual',
                suffixIcon: const Icon(Icons.calendar_today_rounded, size: 18),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _selectedServiceDate,
                  firstDate: DateTime(2000),
                  lastDate: DateTime(2100),
                );
                if (picked != null && mounted) {
                  setState(() {
                    _selectedServiceDate = picked;
                    _dateController.text =
                        '${picked.day} ${_monthName(picked.month)} ${picked.year}';
                  });
                }
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _workshopController,
              decoration: InputDecoration(
                labelText: l10n.workshopLabel,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _mileageController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: l10n.vehicleMileageKmLabel,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _costController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: l10n.serviceCostLabel,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _notesController,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: l10n.additionalNotesLabel,
                hintText: l10n.additionalNotesHint,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.primary,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: _isSavingRecord ? null : _saveCompletedServiceRecord,
              icon: _isSavingRecord
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.lock_outline_rounded, size: 18),
              label: Text(
                _isSavingRecord ? 'Menyimpan...' : l10n.saveAndHashBlockBtn,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dialogInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
