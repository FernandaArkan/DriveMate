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
require_once __DIR__ . '/qrcode.php';
require_once __DIR__ . '/pdf_generator.php';
require_once __DIR__ . '/blockchain.php';

$config = require __DIR__ . '/config.php';

function respond(int $status, array $payload): never
{
    http_response_code($status);
    echo json_encode($payload, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
    exit;
}

try {
    $input = [];
    if (($_SERVER['REQUEST_METHOD'] ?? 'GET') === 'POST') {
        $raw = file_get_contents('php://input');
        $decoded = json_decode($raw ?: '', true);
        $input = is_array($decoded) ? $decoded : $_POST;
    } else {
        $input = $_GET;
    }

    $serviceRecordId = filter_var(
        $input['service_record_id'] ?? $input['service_id'] ?? null,
        FILTER_VALIDATE_INT
    );
    $localServiceRecordId = filter_var(
        $input['local_service_record_id'] ?? $input['local_id'] ?? null,
        FILTER_VALIDATE_INT
    );
    $recordHash = trim((string) ($input['record_hash'] ?? $input['hash'] ?? ''));
    $vehicleId = filter_var($input['vehicle_id'] ?? null, FILTER_VALIDATE_INT);
    $userId = filter_var($input['user_id'] ?? null, FILTER_VALIDATE_INT);
    $forceRegenerate = filter_var($input['force_regenerate'] ?? false, FILTER_VALIDATE_BOOLEAN);

    if ((!$serviceRecordId || $serviceRecordId < 1) && (!$localServiceRecordId || $localServiceRecordId < 1) && $recordHash === '') {
        respond(400, ['success' => false, 'message' => 'service_record_id wajib diisi dengan ID yang valid.']);
    }

    $tableServiceRecords = dm_resolve_service_table($pdo);
    $columns = dm_ensure_service_record_columns($pdo, $tableServiceRecords);
    dm_ensure_blockchain_records_table($pdo);

    $vehicleColumn = dm_first_matching_column($columns, ['vehicle_id', 'vehicleid', 'vehicleId']);
    if ($vehicleColumn === null) {
        respond(500, [
            'success' => false,
            'message' => 'Kolom kendaraan pada tabel servis tidak ditemukan.',
        ]);
    }

    $serviceRecord = null;
    if ($serviceRecordId && $serviceRecordId > 0) {
        $stmtSvc = $pdo->prepare(
            "SELECT * FROM public.{$tableServiceRecords} WHERE id = :id LIMIT 1"
        );
        $stmtSvc->execute(['id' => $serviceRecordId]);
        $candidate = $stmtSvc->fetch(PDO::FETCH_ASSOC) ?: null;
        if ($candidate) {
            $candVid = (int) ($candidate[$vehicleColumn] ?? 0);
            if (!$vehicleId || $vehicleId <= 0 || $candVid === $vehicleId) {
                $serviceRecord = $candidate;
            } elseif ($recordHash === '' && (!$localServiceRecordId || $localServiceRecordId < 1)) {
                $serviceRecord = $candidate;
            }
        }
    }

    // Fallback resolusi jika record disinkronkan via local_id atau hash pada kendaraan milik pengguna.
    if (!$serviceRecord && $vehicleId && $vehicleId > 0) {
        if ($recordHash !== '' && in_array('hash', $columns, true)) {
            $stmtHash = $pdo->prepare(
                "SELECT * FROM public.{$tableServiceRecords} WHERE {$vehicleColumn} = :vid AND hash = :hash LIMIT 1"
            );
            $stmtHash->execute(['vid' => $vehicleId, 'hash' => $recordHash]);
            $serviceRecord = $stmtHash->fetch(PDO::FETCH_ASSOC) ?: null;
        }
        if (!$serviceRecord && $localServiceRecordId && $localServiceRecordId > 0 && in_array('local_id', $columns, true)) {
            $stmtLocal = $pdo->prepare(
                "SELECT * FROM public.{$tableServiceRecords} WHERE {$vehicleColumn} = :vid AND local_id = :lid LIMIT 1"
            );
            $stmtLocal->execute(['vid' => $vehicleId, 'lid' => $localServiceRecordId]);
            $serviceRecord = $stmtLocal->fetch(PDO::FETCH_ASSOC) ?: null;
        }
    }

    // Fallback tambahan jika client mengirim ID kendaraan lokal dan hash/local_id milik user tersebut.
    if (!$serviceRecord && $userId && $userId > 0 && ($recordHash !== '' || ($localServiceRecordId && $localServiceRecordId > 0))) {
        if ($recordHash !== '' && in_array('hash', $columns, true)) {
            $stmtUserHash = $pdo->prepare(
                "SELECT sr.* FROM public.{$tableServiceRecords} sr
                 INNER JOIN public.vehicles v ON sr.{$vehicleColumn} = v.id
                 WHERE v.user_id = :uid AND sr.hash = :hash
                 LIMIT 1"
            );
            $stmtUserHash->execute(['uid' => $userId, 'hash' => $recordHash]);
            $serviceRecord = $stmtUserHash->fetch(PDO::FETCH_ASSOC) ?: null;
            if ($serviceRecord) {
                $vehicleId = (int) ($serviceRecord[$vehicleColumn] ?? $vehicleId);
            }
        }
        if (!$serviceRecord && $localServiceRecordId && $localServiceRecordId > 0 && in_array('local_id', $columns, true)) {
            $stmtUserLocal = $pdo->prepare(
                "SELECT sr.* FROM public.{$tableServiceRecords} sr
                 INNER JOIN public.vehicles v ON sr.{$vehicleColumn} = v.id
                 WHERE v.user_id = :uid AND sr.local_id = :lid
                 ORDER BY sr.id DESC
                 LIMIT 1"
            );
            $stmtUserLocal->execute(['uid' => $userId, 'lid' => $localServiceRecordId]);
            $serviceRecord = $stmtUserLocal->fetch(PDO::FETCH_ASSOC) ?: null;
            if ($serviceRecord) {
                $vehicleId = (int) ($serviceRecord[$vehicleColumn] ?? $vehicleId);
            }
        }
    }

    if (!$serviceRecord) {
        respond(404, [
            'success' => false,
            'message' => 'Data servis tidak ditemukan.',
            'service_record_id' => $serviceRecordId,
            'table' => $tableServiceRecords,
        ]);
    }

    $serviceRecord = dm_normalize_service_record($serviceRecord);
    $resolvedServiceRecordId = (int) ($serviceRecord['id'] ?? $serviceRecordId ?? 0);

    // Pastikan hanya catatan servis aktual yang sudah selesai yang diproses Blockchain & PDF.
    if (strtolower(trim((string) ($serviceRecord['status'] ?? 'Selesai'))) !== 'selesai') {
        respond(400, [
            'success' => false,
            'message' => 'Hanya catatan servis dengan status Selesai yang dapat dibuatkan sertifikat PDF Blockchain.',
        ]);
    }

    $resolvedVehicleId = (int) ($serviceRecord[$vehicleColumn] ?? $serviceRecord['vehicle_id'] ?? 0);
    if ($resolvedVehicleId < 1) {
        respond(404, [
            'success' => false,
            'message' => 'ID kendaraan pada catatan servis tidak valid.',
            'service_record_id' => $resolvedServiceRecordId,
        ]);
    }

    if ($vehicleId && $vehicleId !== $resolvedVehicleId) {
        respond(400, [
            'success' => false,
            'message' => 'Catatan servis tidak sesuai dengan kendaraan yang diberikan.',
        ]);
    }

    $stmtVeh = $pdo->prepare('SELECT * FROM public.vehicles WHERE id = :id LIMIT 1');
    $stmtVeh->execute(['id' => $resolvedVehicleId]);
    $vehicle = $stmtVeh->fetch(PDO::FETCH_ASSOC);
    if (!$vehicle) {
        respond(404, ['success' => false, 'message' => 'Data kendaraan tidak ditemukan.']);
    }

    if ($userId && $userId > 0 && (int) ($vehicle['user_id'] ?? 0) !== $userId) {
        respond(403, ['success' => false, 'message' => 'Akses ditolak: kendaraan bukan milik pengguna ini.']);
    }

    // Pastikan catatan servis memiliki hash SHA-256 yang valid.
    if (trim((string) ($serviceRecord['hash'] ?? '')) === '') {
        if (trim((string) ($serviceRecord['prev_hash'] ?? '')) === '') {
            $serviceRecord['prev_hash'] = str_repeat('0', 64);
        }
        $computedSvcHash = dm_compute_service_hash($serviceRecord);
        $serviceRecord['hash'] = $computedSvcHash;
        if (in_array('hash', $columns, true)) {
            $updHash = $pdo->prepare("UPDATE public.{$tableServiceRecords} SET hash = :hash WHERE id = :id");
            $updHash->execute(['hash' => $computedSvcHash, 'id' => $resolvedServiceRecordId]);
        }
    }

    $storageDir = __DIR__ . '/storage/pdf';
    if (!is_dir($storageDir) && !mkdir($storageDir, 0775, true) && !is_dir($storageDir)) {
        throw new RuntimeException('Folder penyimpanan PDF tidak dapat dibuat.');
    }

    $appBaseUrl = rtrim((string) ($config['app_base_url'] ?? 'https://drivemate-3c397.containers.snapdeploy.app'), '/');
    if (!empty($_SERVER['HTTP_HOST'])) {
        $host = $_SERVER['HTTP_HOST'];
        if (str_contains($host, 'localhost') || str_contains($host, '127.0.0.1') || str_contains($host, '10.0.2.2')) {
            $proto = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off') ? 'https' : 'http';
            $appBaseUrl = "{$proto}://{$host}";
        }
    }

    // Ambil sertifikat yang sudah ada jika valid dan belum diminta dibuat ulang.
    $existingRecord = null;
    try {
        $stmtExisting = $pdo->prepare(
            'SELECT * FROM public.blockchain_records WHERE service_record_id = :service_id ORDER BY id DESC LIMIT 1'
        );
        $stmtExisting->execute(['service_id' => $resolvedServiceRecordId]);
        $existingRecord = $stmtExisting->fetch(PDO::FETCH_ASSOC);
    } catch (Throwable $ignored) {
        $existingRecord = null;
    }

    if ($existingRecord && !$forceRegenerate && !empty($existingRecord['document_id'])) {
        $existingId = (string) $existingRecord['document_id'];
        $existingPath = (string) ($existingRecord['pdf_path'] ?? ($storageDir . '/' . $existingId . '.pdf'));
        $expectedDocHash = strtolower(trim((string) ($existingRecord['document_hash'] ?? '')));

        if (is_file($existingPath) && $expectedDocHash !== '') {
            $actualFileHash = strtolower(hash_file('sha256', $existingPath) ?: '');
            if ($actualFileHash !== '' && hash_equals($expectedDocHash, $actualFileHash)) {
                $cachedStatus = (string) ($existingRecord['verification_status'] ?? 'pending');
                $cachedNetwork = (string) ($existingRecord['network_name'] ?? ($config['blockchain_network_name'] ?? 'Polygon Amoy Testnet'));
                respond(200, [
                    'success' => true,
                    'message' => 'Sertifikat yang sudah ada ditemukan.',
                    'data' => [
                        'document_id' => $existingId,
                        'service_record_id' => $resolvedServiceRecordId,
                        'document_hash' => $existingRecord['document_hash'],
                        'verification_status' => $cachedStatus,
                        'transaction_hash' => $existingRecord['transaction_hash'] ?? null,
                        'network_name' => $cachedNetwork,
                        'contract_address' => $existingRecord['contract_address'] ?? null,
                        'verification_url' => $appBaseUrl . '/api/verify.php?document_id=' . rawurlencode($existingId),
                        'pdf_url' => $appBaseUrl . '/api/view_pdf.php?document_id=' . rawurlencode($existingId),
                        'pdf_download_url' => $appBaseUrl . '/api/view_pdf.php?document_id=' . rawurlencode($existingId) . '&download=1',
                        'created_at' => $existingRecord['created_at'] ?? null,
                        'blockchain_message' => 'Sertifikat digital dan hash SHA-256 tersedia pada arsip DriveMate.',
                        'is_cached' => true,
                    ],
                ]);
            }
        }
    }

    // UUID v4 untuk ID dokumen.
    $bytes = random_bytes(16);
    $bytes[6] = chr((ord($bytes[6]) & 0x0f) | 0x40);
    $bytes[8] = chr((ord($bytes[8]) & 0x3f) | 0x80);
    $hex = bin2hex($bytes);
    $documentId = substr($hex, 0, 8) . '-' . substr($hex, 8, 4) . '-' .
                  substr($hex, 12, 4) . '-' . substr($hex, 16, 4) . '-' . substr($hex, 20, 12);

    $verificationUrl = $appBaseUrl . '/api/verify.php?document_id=' . rawurlencode($documentId);

    $generator = new PdfCertificateGenerator(
        $vehicle,
        $serviceRecord,
        $documentId,
        $verificationUrl,
        date('Y-m-d H:i:s T')
    );
    $pdfBinary = $generator->generate();
    if (!is_string($pdfBinary) || $pdfBinary === '') {
        throw new RuntimeException('Generator PDF tidak menghasilkan isi PDF.');
    }

    $documentHash = hash('sha256', $pdfBinary);
    $pdfFilePath = $storageDir . '/' . $documentId . '.pdf';
    if (file_put_contents($pdfFilePath, $pdfBinary, LOCK_EX) === false) {
        throw new RuntimeException('PDF gagal disimpan.');
    }

    // Catat ke smart contract blockchain bila terkonfigurasi, atau pending bila belum dikonfigurasi.
    $blockchain = new BlockchainService($config);
    $bcResult = $blockchain->recordDocument($documentId, $documentHash, $resolvedServiceRecordId);

    $rawStatus = strtolower((string) ($bcResult['status'] ?? 'pending'));
    $verificationStatus = in_array($rawStatus, ['verified', 'pending', 'unconfirmed', 'failed'], true)
        ? $rawStatus
        : 'pending';
    $transactionHash = $bcResult['transaction_hash'] ?? null;
    $networkName = (string) ($bcResult['network_name'] ?? ($config['blockchain_network_name'] ?? 'Polygon Amoy Testnet'));
    $contractAddress = $bcResult['contract_address'] ?? null;

    $stmtInsert = $pdo->prepare(
        'INSERT INTO public.blockchain_records
            (document_id, service_record_id, document_hash, transaction_hash,
             network_name, contract_address, pdf_path, verification_status, created_at)
         VALUES
            (:document_id, :service_record_id, :document_hash, :transaction_hash,
             :network_name, :contract_address, :pdf_path, :verification_status, NOW())
         RETURNING id, document_id, service_record_id, document_hash, transaction_hash,
                   network_name, contract_address, pdf_path, verification_status, created_at'
    );
    $stmtInsert->execute([
        'document_id' => $documentId,
        'service_record_id' => $resolvedServiceRecordId,
        'document_hash' => $documentHash,
        'transaction_hash' => $transactionHash,
        'network_name' => $networkName,
        'contract_address' => $contractAddress,
        'pdf_path' => $pdfFilePath,
        'verification_status' => $verificationStatus,
    ]);
    $savedRecord = $stmtInsert->fetch(PDO::FETCH_ASSOC);

    respond(201, [
        'success' => true,
        'message' => 'PDF sertifikat servis berhasil dibuat dan hash dokumen telah dicatat.',
        'data' => [
            'document_id' => $documentId,
            'service_record_id' => $resolvedServiceRecordId,
            'document_hash' => $documentHash,
            'verification_status' => $verificationStatus,
            'transaction_hash' => $transactionHash,
            'network_name' => $networkName,
            'contract_address' => $contractAddress,
            'pdf_path' => $pdfFilePath,
            'verification_url' => $verificationUrl,
            'pdf_url' => $appBaseUrl . '/api/view_pdf.php?document_id=' . rawurlencode($documentId),
            'pdf_download_url' => $appBaseUrl . '/api/view_pdf.php?document_id=' . rawurlencode($documentId) . '&download=1',
            'blockchain_message' => $bcResult['message'] ?? '',
            'created_at' => $savedRecord['created_at'] ?? date('Y-m-d H:i:s T'),
        ],
    ]);
} catch (Throwable $e) {
    error_log('Generate PDF/blockchain error: ' . $e->getMessage());
    respond(500, [
        'success' => false,
        'message' => 'Gagal membuat sertifikat PDF: ' . $e->getMessage(),
    ]);
}
