<?php
declare(strict_types=1);

header('Content-Type: application/json; charset=utf-8');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') === 'OPTIONS') {
    http_response_code(204);
    exit;
}

require_once __DIR__ . '/db.php';
require_once __DIR__ . '/schema_helper.php';

function respond_service(int $status, array $payload): never
{
    http_response_code($status);
    echo json_encode($payload, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
    exit;
}

try {
    $method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
    $table = dm_resolve_service_table($pdo);
    $columns = dm_ensure_service_record_columns($pdo, $table);

    $vehicleCol = dm_first_matching_column($columns, ['vehicle_id', 'vehicleid', 'vehicleId']) ?? 'vehicle_id';

    if ($method === 'GET') {
        $userId = filter_input(INPUT_GET, 'user_id', FILTER_VALIDATE_INT);
        $vehicleId = filter_input(INPUT_GET, 'vehicle_id', FILTER_VALIDATE_INT);

        if (!$userId || $userId < 1) {
            respond_service(400, [
                'success' => false,
                'message' => 'user_id wajib diisi dengan ID yang valid.',
            ]);
        }

        $sql = "SELECT sr.*
                FROM public.{$table} sr
                INNER JOIN public.vehicles v ON sr.{$vehicleCol} = v.id
                WHERE v.user_id = :user_id";
        $params = ['user_id' => $userId];

        if (in_array('status', $columns, true)) {
            $sql .= " AND LOWER(COALESCE(NULLIF(TRIM(sr.status), ''), 'selesai')) = 'selesai'";
        }

        if ($vehicleId && $vehicleId > 0) {
            $sql .= " AND sr.{$vehicleCol} = :vehicle_id";
            $params['vehicle_id'] = $vehicleId;
        }
        $sql .= ' ORDER BY sr.id DESC';

        $stmt = $pdo->prepare($sql);
        $stmt->execute($params);
        $rows = $stmt->fetchAll(PDO::FETCH_ASSOC);

        $records = array_map('dm_normalize_service_record', $rows);
        respond_service(200, [
            'success' => true,
            'data' => $records,
        ]);
    }

    if ($method === 'POST') {
        $raw = file_get_contents('php://input');
        $input = json_decode($raw ?: '', true);

        if (!is_array($input)) {
            respond_service(400, [
                'success' => false,
                'message' => 'Format JSON tidak valid.',
            ]);
        }

        $userId = filter_var($input['user_id'] ?? null, FILTER_VALIDATE_INT);
        $vehicleId = filter_var($input['vehicle_id'] ?? $input['vehicleId'] ?? null, FILTER_VALIDATE_INT);
        $localId = filter_var($input['local_id'] ?? $input['localId'] ?? null, FILTER_VALIDATE_INT);
        $localVehicleId = filter_var($input['local_vehicle_id'] ?? $input['localVehicleId'] ?? null, FILTER_VALIDATE_INT);
        $rawTitle = (string) ($input['title'] ?? $input['description'] ?? '');
        $title = trim($rawTitle);
        $rawServiceType = (string) ($input['service_type'] ?? $input['serviceType'] ?? 'Servis');
        $serviceType = trim($rawServiceType);
        $rawDate = (string) ($input['date'] ?? $input['service_date'] ?? '');
        $date = trim($rawDate);
        $mileage = filter_var($input['mileage'] ?? 0, FILTER_VALIDATE_INT);
        $rawWorkshop = (string) ($input['workshop'] ?? 'Bengkel');
        $workshop = trim($rawWorkshop);
        $cost = filter_var($input['cost'] ?? 0, FILTER_VALIDATE_INT);
        $rawNotes = (string) ($input['notes'] ?? '');
        $notes = trim($rawNotes);
        $status = trim((string) ($input['status'] ?? 'Selesai'));
        $prevHash = trim((string) ($input['prev_hash'] ?? $input['prevHash'] ?? str_repeat('0', 64)));
        $hash = trim((string) ($input['hash'] ?? ''));
        $timestamp = trim((string) ($input['timestamp'] ?? date('c')));

        if (!$userId || $userId < 1 || !$vehicleId || $vehicleId < 1 || $title === '') {
            respond_service(400, [
                'success' => false,
                'message' => 'user_id, vehicle_id, dan title wajib diisi.',
            ]);
        }

        if (strtolower($status) !== 'selesai') {
            respond_service(400, [
                'success' => false,
                'message' => 'Hanya catatan servis dengan status Selesai yang dapat disimpan ke riwayat servis & blockchain.',
            ]);
        }

        if ($hash !== '') {
            // Pertahankan isi string persis seperti saat hash dihitung oleh client agar verifikasi hash tetap cocok.
            $title = $rawTitle;
            $serviceType = $rawServiceType !== '' ? $rawServiceType : 'Servis';
            $date = $rawDate;
            $workshop = $rawWorkshop;
            $notes = $rawNotes;
        }

        // Pastikan kendaraan benar-benar milik user_id yang meminta
        $vehStmt = $pdo->prepare('SELECT id, user_id FROM public.vehicles WHERE id = :vid LIMIT 1');
        $vehStmt->execute(['vid' => $vehicleId]);
        $vehicle = $vehStmt->fetch(PDO::FETCH_ASSOC);

        if (!$vehicle) {
            respond_service(404, [
                'success' => false,
                'message' => 'Kendaraan tidak ditemukan di server.',
            ]);
        }
        if ((int) ($vehicle['user_id'] ?? 0) !== $userId) {
            respond_service(403, [
                'success' => false,
                'message' => 'Akses ditolak: kendaraan bukan milik pengguna ini.',
            ]);
        }

        // Cek duplikasi idempoten berdasarkan hash atau local_id
        if ($hash !== '' && in_array('hash', $columns, true)) {
            $dupStmt = $pdo->prepare(
                "SELECT * FROM public.{$table} WHERE {$vehicleCol} = :vid AND hash = :hash LIMIT 1"
            );
            $dupStmt->execute(['vid' => $vehicleId, 'hash' => $hash]);
            $existing = $dupStmt->fetch(PDO::FETCH_ASSOC);
            if ($existing) {
                respond_service(200, [
                    'success' => true,
                    'message' => 'Catatan servis sudah tersinkron sebelumnya.',
                    'data' => dm_normalize_service_record($existing),
                ]);
            }
        }

        if ($localId && $localId > 0 && in_array('local_id', $columns, true)) {
            $dupLocal = $pdo->prepare(
                "SELECT * FROM public.{$table} WHERE {$vehicleCol} = :vid AND local_id = :lid LIMIT 1"
            );
            $dupLocal->execute(['vid' => $vehicleId, 'lid' => $localId]);
            $existingLocal = $dupLocal->fetch(PDO::FETCH_ASSOC);
            if ($existingLocal) {
                respond_service(200, [
                    'success' => true,
                    'message' => 'Catatan servis sudah tersinkron sebelumnya.',
                    'data' => dm_normalize_service_record($existingLocal),
                ]);
            }
        }

        // Hitung hash jika tidak dikirim
        if ($hash === '') {
            $rawData = implode('|', [
                $vehicleId,
                $title,
                $serviceType,
                $date,
                $mileage !== false ? $mileage : 0,
                $workshop,
                $cost !== false ? $cost : 0,
                $notes,
                $status,
                $prevHash,
                $timestamp,
            ]);
            $hash = hash('sha256', $rawData);
        }

        $candidateValues = [
            $vehicleCol => $vehicleId,
            'user_id' => $userId,
            'local_id' => $localId ?: null,
            'local_vehicle_id' => ($localVehicleId && $localVehicleId > 0) ? $localVehicleId : null,
            'title' => $title,
            'description' => $title,
            'service_type' => $serviceType !== '' ? $serviceType : 'Servis',
            'date' => $date !== '' ? $date : date('Y-m-d'),
            'service_date' => dm_parse_display_date_to_ymd($date),
            'mileage' => $mileage !== false ? max(0, $mileage) : 0,
            'workshop' => $workshop !== '' ? $workshop : 'Bengkel',
            'cost' => $cost !== false ? max(0, $cost) : 0,
            'notes' => $notes,
            'status' => 'Selesai',
            'prev_hash' => $prevHash,
            'hash' => $hash,
            'timestamp' => $timestamp,
        ];

        $insertCols = [];
        $insertPlaceholders = [];
        $insertParams = [];

        foreach ($candidateValues as $colName => $val) {
            if (in_array($colName, $columns, true)) {
                $insertCols[] = $colName;
                $insertPlaceholders[] = ':' . $colName;
                $insertParams[$colName] = $val;
            }
        }

        $sql = "INSERT INTO public.{$table} (" . implode(', ', $insertCols) . ")
                VALUES (" . implode(', ', $insertPlaceholders) . ")
                RETURNING *";
        $insertStmt = $pdo->prepare($sql);
        $insertStmt->execute($insertParams);
        $created = $insertStmt->fetch(PDO::FETCH_ASSOC);

        respond_service(201, [
            'success' => true,
            'message' => 'Catatan servis berhasil disimpan ke server.',
            'data' => dm_normalize_service_record($created ?: []),
        ]);
    }

    header('Allow: GET, POST, OPTIONS');
    respond_service(405, [
        'success' => false,
        'message' => 'Metode HTTP tidak didukung.',
    ]);
} catch (Throwable $e) {
    error_log('Service Records API error: ' . $e->getMessage());
    respond_service(500, [
        'success' => false,
        'message' => 'Terjadi kesalahan saat memproses catatan servis: ' . $e->getMessage(),
    ]);
}
