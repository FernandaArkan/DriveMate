<?php

/**
 * Schema & migration helper for DriveMate PostgreSQL backend.
 * Uses additive-only, non-destructive DDL and dynamic column detection
 * to preserve all existing tables and data.
 */

function dm_resolve_service_table(PDO $pdo): string
{
    $stmt = $pdo->query(
        "SELECT table_name FROM information_schema.tables
         WHERE table_schema = 'public'
           AND table_name IN ('service_records', 'service_record')
         ORDER BY CASE WHEN table_name = 'service_records' THEN 1 ELSE 2 END"
    );
    $tables = $stmt->fetchAll(PDO::FETCH_COLUMN) ?: [];
    if (count($tables) === 1 && in_array($tables[0], ['service_records', 'service_record'], true)) {
        return $tables[0];
    }
    if (count($tables) > 1) {
        // Jika keduanya ada, prioritaskan tabel yang sudah berisi data agar data lama tetap terbaca.
        foreach (['service_records', 'service_record'] as $candidate) {
            if (in_array($candidate, $tables, true)) {
                try {
                    $hasRows = $pdo->query("SELECT 1 FROM public.{$candidate} LIMIT 1")->fetchColumn();
                    if ($hasRows !== false) {
                        return $candidate;
                    }
                } catch (Throwable $ignored) {
                }
            }
        }
        return 'service_records';
    }

    // Create service_records only if neither table exists yet.
    $pdo->exec(
        "CREATE TABLE IF NOT EXISTS public.service_records (
            id SERIAL PRIMARY KEY,
            user_id INTEGER,
            vehicle_id INTEGER NOT NULL,
            local_id INTEGER,
            title VARCHAR(255),
            description VARCHAR(255),
            service_type VARCHAR(64) DEFAULT 'Servis',
            date VARCHAR(64),
            service_date VARCHAR(64),
            mileage INTEGER NOT NULL DEFAULT 0,
            workshop VARCHAR(255) DEFAULT 'Bengkel',
            cost INTEGER NOT NULL DEFAULT 0,
            notes TEXT,
            status VARCHAR(32) NOT NULL DEFAULT 'Selesai',
            prev_hash VARCHAR(128),
            hash VARCHAR(128),
            timestamp VARCHAR(64),
            created_at TIMESTAMP NOT NULL DEFAULT NOW()
        )"
    );

    return 'service_records';
}

function dm_get_table_columns(PDO $pdo, string $table): array
{
    $stmt = $pdo->prepare(
        "SELECT column_name FROM information_schema.columns
         WHERE table_schema = 'public' AND table_name = :table_name"
    );
    $stmt->execute(['table_name' => $table]);
    return $stmt->fetchAll(PDO::FETCH_COLUMN) ?: [];
}

function dm_first_matching_column(array $columns, array $candidates): ?string
{
    foreach ($candidates as $candidate) {
        if (in_array($candidate, $columns, true)) {
            return $candidate;
        }
    }
    return null;
}

function dm_ensure_vehicle_spec_columns(PDO $pdo): array
{
    $alters = [
        'ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS vehicle_type VARCHAR(64)',
        'ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS engine_spec VARCHAR(128)',
    ];
    foreach ($alters as $sql) {
        try {
            $pdo->exec($sql);
        } catch (Throwable $ignored) {
            // Keep running cleanly if DB user lacks ALTER privileges.
        }
    }
    return dm_get_table_columns($pdo, 'vehicles');
}

function dm_ensure_service_record_columns(PDO $pdo, string $table): array
{
    $alters = [
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS user_id INTEGER",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS local_id INTEGER",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS local_vehicle_id INTEGER",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS title VARCHAR(255)",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS service_type VARCHAR(64) DEFAULT 'Servis'",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS date VARCHAR(64)",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS mileage INTEGER DEFAULT 0",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS workshop VARCHAR(255)",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS cost INTEGER DEFAULT 0",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS notes TEXT",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS status VARCHAR(32) DEFAULT 'Selesai'",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS prev_hash VARCHAR(128)",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS hash VARCHAR(128)",
        "ALTER TABLE public.{$table} ADD COLUMN IF NOT EXISTS timestamp VARCHAR(64)",
    ];
    foreach ($alters as $sql) {
        try {
            $pdo->exec($sql);
        } catch (Throwable $ignored) {
            // Keep running cleanly if column already exists or DDL is restricted.
        }
    }
    return dm_get_table_columns($pdo, $table);
}

function dm_ensure_service_plans_table(PDO $pdo): void
{
    $pdo->exec(
        "CREATE TABLE IF NOT EXISTS public.service_plans (
            id SERIAL PRIMARY KEY,
            user_id INTEGER NOT NULL,
            vehicle_id INTEGER NOT NULL,
            local_id INTEGER,
            category VARCHAR(64) NOT NULL,
            sub_category VARCHAR(128),
            product_name VARCHAR(255) NOT NULL,
            brand VARCHAR(128) NOT NULL,
            specifications TEXT,
            ai_detail TEXT,
            selection_reason TEXT,
            status VARCHAR(32) NOT NULL DEFAULT 'Direncanakan',
            completed_service_record_id INTEGER,
            created_at TIMESTAMP NOT NULL DEFAULT NOW(),
            updated_at TIMESTAMP NOT NULL DEFAULT NOW()
        )"
    );

    $alters = [
        'ALTER TABLE public.service_plans ADD COLUMN IF NOT EXISTS local_id INTEGER',
        'ALTER TABLE public.service_plans ADD COLUMN IF NOT EXISTS sub_category VARCHAR(128)',
        'ALTER TABLE public.service_plans ADD COLUMN IF NOT EXISTS specifications TEXT',
        'ALTER TABLE public.service_plans ADD COLUMN IF NOT EXISTS ai_detail TEXT',
        'ALTER TABLE public.service_plans ADD COLUMN IF NOT EXISTS selection_reason TEXT',
        'ALTER TABLE public.service_plans ADD COLUMN IF NOT EXISTS completed_service_record_id INTEGER',
        'ALTER TABLE public.service_plans ADD COLUMN IF NOT EXISTS updated_at TIMESTAMP DEFAULT NOW()',
    ];
    foreach ($alters as $sql) {
        try {
            $pdo->exec($sql);
        } catch (Throwable $ignored) {
            // Keep running cleanly if DDL is restricted.
        }
    }
}

function dm_ensure_blockchain_records_table(PDO $pdo): void
{
    $pdo->exec(
        "CREATE TABLE IF NOT EXISTS public.blockchain_records (
            id SERIAL PRIMARY KEY,
            document_id VARCHAR(64) NOT NULL UNIQUE,
            service_record_id INTEGER NOT NULL,
            document_hash VARCHAR(128) NOT NULL,
            transaction_hash VARCHAR(128),
            network_name VARCHAR(128),
            contract_address VARCHAR(128),
            pdf_path TEXT,
            verification_status VARCHAR(32) NOT NULL DEFAULT 'pending',
            created_at TIMESTAMP NOT NULL DEFAULT NOW()
        )"
    );
}

function dm_parse_display_date_to_ymd(string $date): string
{
    $trimmed = trim($date);
    if ($trimmed === '') {
        return date('Y-m-d');
    }
    if (preg_match('/^\d{4}-\d{2}-\d{2}$/', $trimmed) === 1) {
        return $trimmed;
    }

    $monthMap = [
        'jan' => '01', 'januari' => '01',
        'feb' => '02', 'februari' => '02',
        'mar' => '03', 'maret' => '03',
        'apr' => '04', 'april' => '04',
        'mei' => '05', 'may' => '05',
        'jun' => '06', 'juni' => '06',
        'jul' => '07', 'juli' => '07',
        'agu' => '08', 'agustus' => '08', 'aug' => '08',
        'sep' => '09', 'september' => '09',
        'okt' => '10', 'oktober' => '10', 'oct' => '10',
        'nov' => '11', 'november' => '11',
        'des' => '12', 'desember' => '12', 'dec' => '12',
    ];

    if (preg_match('/^(\d{1,2})\s+([A-Za-z]+)\s+(\d{4})$/', $trimmed, $m) === 1) {
        $day = str_pad($m[1], 2, '0', STR_PAD_LEFT);
        $monKey = strtolower($m[2]);
        $year = $m[3];
        if (isset($monthMap[$monKey])) {
            return "{$year}-{$monthMap[$monKey]}-{$day}";
        }
    }

    $ts = strtotime($trimmed);
    if ($ts !== false) {
        return date('Y-m-d', $ts);
    }

    return date('Y-m-d');
}

function dm_pick_non_empty(array $row, array $keys, string $fallback = ''): string
{
    foreach ($keys as $k) {
        if (isset($row[$k]) && trim((string) $row[$k]) !== '') {
            return (string) $row[$k];
        }
    }
    return $fallback;
}

function dm_normalize_service_record(array $row): array
{
    $vehicleId = $row['vehicle_id'] ?? $row['vehicleId'] ?? $row['vehicleid'] ?? 0;
    $title = dm_pick_non_empty($row, ['title', 'description']);
    $date = dm_pick_non_empty($row, ['date', 'service_date']);
    $serviceType = dm_pick_non_empty($row, ['service_type', 'serviceType'], 'Servis');
    $prevHash = dm_pick_non_empty($row, ['prev_hash', 'prevHash']);
    $workshop = array_key_exists('workshop', $row) && $row['workshop'] !== null
        ? (string) $row['workshop']
        : '';
    $status = dm_pick_non_empty($row, ['status'], 'Selesai');

    $row['vehicle_id'] = (int) $vehicleId;
    $row['user_id'] = isset($row['user_id']) ? (int) $row['user_id'] : null;
    $row['local_id'] = isset($row['local_id']) ? (int) $row['local_id'] : null;
    $row['local_vehicle_id'] = isset($row['local_vehicle_id']) ? (int) $row['local_vehicle_id'] : null;
    $row['title'] = $title;
    $row['date'] = $date;
    $row['service_type'] = $serviceType;
    $row['prev_hash'] = $prevHash;
    $row['hash'] = (string) ($row['hash'] ?? '');
    $row['status'] = $status;
    $row['workshop'] = $workshop;
    $row['notes'] = (string) ($row['notes'] ?? '');
    $row['cost'] = (int) ($row['cost'] ?? 0);
    $row['mileage'] = (int) ($row['mileage'] ?? 0);
    $row['timestamp'] = dm_pick_non_empty($row, ['timestamp'], $date);

    return $row;
}

function dm_compute_service_hash(array $record, ?int $vehicleIdOverride = null): string
{
    $vid = $vehicleIdOverride ?? (int) ($record['vehicle_id'] ?? 0);
    $title = (string) ($record['title'] ?? '');
    $serviceType = (string) ($record['service_type'] ?? 'Servis');
    $date = (string) ($record['date'] ?? '');
    $mileage = (int) ($record['mileage'] ?? 0);
    $workshop = (string) ($record['workshop'] ?? 'Bengkel');
    $cost = (int) ($record['cost'] ?? 0);
    $notes = (string) ($record['notes'] ?? '');
    $status = (string) ($record['status'] ?? 'Selesai');
    $prevHash = (string) ($record['prev_hash'] ?? str_repeat('0', 64));
    $timestamp = (string) ($record['timestamp'] ?? $date);

    $raw = implode('|', [
        $vid,
        $title,
        $serviceType,
        $date,
        $mileage,
        $workshop,
        $cost,
        $notes,
        $status,
        $prevHash,
        $timestamp,
    ]);

    return hash('sha256', $raw);
}

function dm_verify_service_record_hash(array $record, ?int $localVehicleId = null): bool
{
    $storedHash = strtolower(trim((string) ($record['hash'] ?? '')));
    if ($storedHash === '') {
        return false;
    }

    $candidates = array_unique(array_filter([
        (int) ($record['vehicle_id'] ?? 0),
        (int) ($record['local_vehicle_id'] ?? 0),
        $localVehicleId ?? 0,
    ], static fn(int $v) => $v > 0));

    foreach ($candidates as $vid) {
        $v2 = dm_compute_service_hash($record, $vid);
        if (hash_equals($storedHash, $v2)) {
            return true;
        }
        $v1Raw = implode('|', [
            $vid,
            (string) ($record['title'] ?? ''),
            (string) ($record['service_type'] ?? 'Servis'),
            (string) ($record['date'] ?? ''),
            (int) ($record['mileage'] ?? 0),
            (string) ($record['workshop'] ?? 'Bengkel'),
            (int) ($record['cost'] ?? 0),
            (string) ($record['prev_hash'] ?? str_repeat('0', 64)),
            (string) ($record['timestamp'] ?? ($record['date'] ?? '')),
        ]);
        if (hash_equals($storedHash, hash('sha256', $v1Raw))) {
            return true;
        }
    }

    return false;
}
