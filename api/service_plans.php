<?php
declare(strict_types=1);

header('Content-Type: application/json; charset=utf-8');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Methods: GET, POST, PUT, DELETE, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') === 'OPTIONS') {
    http_response_code(204);
    exit;
}

require_once __DIR__ . '/db.php';
require_once __DIR__ . '/schema_helper.php';

function respond_plan(int $status, array $payload): never
{
    http_response_code($status);
    echo json_encode($payload, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
    exit;
}

function format_plan_row(array $row): array
{
    return [
        'id' => (int) $row['id'],
        'user_id' => (int) $row['user_id'],
        'vehicle_id' => (int) $row['vehicle_id'],
        'local_id' => isset($row['local_id']) ? (int) $row['local_id'] : null,
        'category' => (string) ($row['category'] ?? ''),
        'sub_category' => $row['sub_category'] ?? null,
        'product_name' => (string) ($row['product_name'] ?? ''),
        'brand' => (string) ($row['brand'] ?? ''),
        'specifications' => (string) ($row['specifications'] ?? ''),
        'ai_detail' => (string) ($row['ai_detail'] ?? ''),
        'selection_reason' => (string) ($row['selection_reason'] ?? ''),
        'status' => (string) ($row['status'] ?? 'Direncanakan'),
        'completed_service_record_id' => isset($row['completed_service_record_id'])
            ? (int) $row['completed_service_record_id']
            : null,
        'created_at' => $row['created_at'] ?? null,
        'updated_at' => $row['updated_at'] ?? null,
    ];
}

try {
    $method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
    dm_ensure_service_plans_table($pdo);

    if ($method === 'GET') {
        $userId = filter_input(INPUT_GET, 'user_id', FILTER_VALIDATE_INT);
        $vehicleId = filter_input(INPUT_GET, 'vehicle_id', FILTER_VALIDATE_INT);

        if (!$userId || $userId < 1) {
            respond_plan(400, [
                'success' => false,
                'message' => 'user_id wajib diisi dengan ID yang valid.',
            ]);
        }

        $sql = 'SELECT * FROM public.service_plans WHERE user_id = :user_id';
        $params = ['user_id' => $userId];
        if ($vehicleId && $vehicleId > 0) {
            $sql .= ' AND vehicle_id = :vehicle_id';
            $params['vehicle_id'] = $vehicleId;
        }
        $sql .= ' ORDER BY id DESC';

        $stmt = $pdo->prepare($sql);
        $stmt->execute($params);
        $rows = $stmt->fetchAll(PDO::FETCH_ASSOC);

        respond_plan(200, [
            'success' => true,
            'data' => array_map('format_plan_row', $rows),
        ]);
    }

    if ($method === 'POST') {
        $raw = file_get_contents('php://input');
        $input = json_decode($raw ?: '', true);
        if (!is_array($input)) {
            respond_plan(400, ['success' => false, 'message' => 'Format JSON tidak valid.']);
        }

        $userId = filter_var($input['user_id'] ?? null, FILTER_VALIDATE_INT);
        $vehicleId = filter_var($input['vehicle_id'] ?? null, FILTER_VALIDATE_INT);
        $localId = filter_var($input['local_id'] ?? null, FILTER_VALIDATE_INT);
        $category = trim((string) ($input['category'] ?? ''));
        $subCategory = trim((string) ($input['sub_category'] ?? ''));
        $productName = trim((string) ($input['product_name'] ?? ''));
        $brand = trim((string) ($input['brand'] ?? ''));
        $specifications = trim((string) ($input['specifications'] ?? ''));
        $aiDetail = trim((string) ($input['ai_detail'] ?? ''));
        $selectionReason = trim((string) ($input['selection_reason'] ?? ''));

        if (!$userId || $userId < 1 || !$vehicleId || $vehicleId < 1 || $category === '' || $productName === '') {
            respond_plan(400, [
                'success' => false,
                'message' => 'user_id, vehicle_id, category, dan product_name wajib diisi.',
            ]);
        }

        // Pastikan kendaraan terdaftar dan milik user_id yang meminta
        $vehStmt = $pdo->prepare('SELECT id, user_id FROM public.vehicles WHERE id = :vid LIMIT 1');
        $vehStmt->execute(['vid' => $vehicleId]);
        $veh = $vehStmt->fetch(PDO::FETCH_ASSOC);
        if (!$veh) {
            respond_plan(404, [
                'success' => false,
                'message' => 'Kendaraan tidak ditemukan di server.',
            ]);
        }
        if ((int) $veh['user_id'] !== $userId) {
            respond_plan(403, [
                'success' => false,
                'message' => 'Akses ditolak: kendaraan bukan milik pengguna ini.',
            ]);
        }

        // Idempoten untuk sinkronisasi offline-first berdasarkan user_id + local_id
        if ($localId && $localId > 0) {
            $dupStmt = $pdo->prepare(
                'SELECT * FROM public.service_plans WHERE user_id = :uid AND local_id = :lid LIMIT 1'
            );
            $dupStmt->execute(['uid' => $userId, 'lid' => $localId]);
            $existingPlan = $dupStmt->fetch(PDO::FETCH_ASSOC);
            if ($existingPlan) {
                respond_plan(200, [
                    'success' => true,
                    'message' => 'Rencana servis sudah tersinkron sebelumnya.',
                    'data' => format_plan_row($existingPlan),
                ]);
            }
        }

        // Status awal selalu 'Direncanakan'
        $stmt = $pdo->prepare(
            "INSERT INTO public.service_plans (
                user_id, vehicle_id, local_id, category, sub_category,
                product_name, brand, specifications, ai_detail, selection_reason,
                status, created_at, updated_at
             ) VALUES (
                :user_id, :vehicle_id, :local_id, :category, :sub_category,
                :product_name, :brand, :specifications, :ai_detail, :selection_reason,
                'Direncanakan', NOW(), NOW()
             )
             RETURNING *"
        );

        $stmt->execute([
            'user_id' => $userId,
            'vehicle_id' => $vehicleId,
            'local_id' => $localId ?: null,
            'category' => $category,
            'sub_category' => $subCategory !== '' ? $subCategory : null,
            'product_name' => $productName,
            'brand' => $brand !== '' ? $brand : '-',
            'specifications' => $specifications,
            'ai_detail' => $aiDetail,
            'selection_reason' => $selectionReason,
        ]);

        $created = $stmt->fetch(PDO::FETCH_ASSOC);

        respond_plan(201, [
            'success' => true,
            'message' => 'Rencana servis berhasil disimpan dengan status Direncanakan.',
            'data' => format_plan_row($created ?: []),
        ]);
    }

    if ($method === 'PUT') {
        $raw = file_get_contents('php://input');
        $input = json_decode($raw ?: '', true);
        if (!is_array($input)) {
            respond_plan(400, ['success' => false, 'message' => 'Format JSON tidak valid.']);
        }

        $id = filter_var($input['id'] ?? null, FILTER_VALIDATE_INT);
        $userId = filter_var($input['user_id'] ?? null, FILTER_VALIDATE_INT);
        $newStatus = trim((string) ($input['status'] ?? ''));
        $completedSvcId = filter_var($input['completed_service_record_id'] ?? null, FILTER_VALIDATE_INT);

        $allowedStatuses = ['Direncanakan', 'Selesai', 'Dibatalkan'];
        if (!$id || $id < 1 || !$userId || $userId < 1 || !in_array($newStatus, $allowedStatuses, true)) {
            respond_plan(400, [
                'success' => false,
                'message' => 'id, user_id, dan status (Direncanakan/Selesai/Dibatalkan) wajib valid.',
            ]);
        }

        $check = $pdo->prepare('SELECT * FROM public.service_plans WHERE id = :id AND user_id = :uid LIMIT 1');
        $check->execute(['id' => $id, 'uid' => $userId]);
        $existing = $check->fetch(PDO::FETCH_ASSOC);
        if (!$existing) {
            respond_plan(404, ['success' => false, 'message' => 'Rencana servis tidak ditemukan.']);
        }

        // Cegah duplikasi konversi atau perubahan status dari rencana yang sudah Selesai
        if ($existing['status'] === 'Selesai') {
            if ($newStatus === 'Selesai') {
                respond_plan(200, [
                    'success' => true,
                    'message' => 'Rencana servis sudah berstatus Selesai.',
                    'data' => format_plan_row($existing),
                ]);
            }
            respond_plan(409, [
                'success' => false,
                'message' => 'Rencana servis yang sudah Selesai tidak dapat diubah statusnya.',
            ]);
        }

        $stmt = $pdo->prepare(
            'UPDATE public.service_plans
             SET status = :status,
                 completed_service_record_id = COALESCE(:completed_id, completed_service_record_id),
                 updated_at = NOW()
             WHERE id = :id AND user_id = :uid
             RETURNING *'
        );
        $stmt->execute([
            'status' => $newStatus,
            'completed_id' => ($newStatus === 'Selesai' && $completedSvcId && $completedSvcId > 0) ? $completedSvcId : null,
            'id' => $id,
            'uid' => $userId,
        ]);

        $updated = $stmt->fetch(PDO::FETCH_ASSOC);

        respond_plan(200, [
            'success' => true,
            'message' => 'Status rencana servis berhasil diperbarui.',
            'data' => format_plan_row($updated ?: []),
        ]);
    }

    if ($method === 'DELETE') {
        $id = filter_input(INPUT_GET, 'id', FILTER_VALIDATE_INT);
        $userId = filter_input(INPUT_GET, 'user_id', FILTER_VALIDATE_INT);

        if (!$id || $id < 1 || !$userId || $userId < 1) {
            respond_plan(400, ['success' => false, 'message' => 'id dan user_id wajib disertakan.']);
        }

        $stmt = $pdo->prepare('DELETE FROM public.service_plans WHERE id = :id AND user_id = :uid');
        $stmt->execute(['id' => $id, 'uid' => $userId]);

        respond_plan(200, [
            'success' => true,
            'message' => 'Rencana servis berhasil dihapus.',
        ]);
    }

    header('Allow: GET, POST, PUT, DELETE, OPTIONS');
    respond_plan(405, ['success' => false, 'message' => 'Metode HTTP tidak didukung.']);
} catch (Throwable $e) {
    error_log('Service Plans API error: ' . $e->getMessage());
    respond_plan(500, [
        'success' => false,
        'message' => 'Terjadi kesalahan sistem pada rencana servis: ' . $e->getMessage(),
    ]);
}
