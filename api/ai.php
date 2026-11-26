<?php
header('Content-Type: application/json; charset=utf-8');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Methods: POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(204);
    exit;
}

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    http_response_code(405);
    echo json_encode([
        'success' => false,
        'message' => 'Method not allowed. Use POST.',
        'reply' => null
    ]);
    exit;
}

$startTime = microtime(true);

function respond($statusCode, array $data)
{
    http_response_code($statusCode);
    echo json_encode(
        $data,
        JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES
    );
    exit;
}

$input = json_decode(file_get_contents('php://input'), true);

if (!is_array($input)) {
    respond(400, [
        'success' => false,
        'message' => 'Invalid JSON request body.',
        'reply' => null
    ]);
}

$mode = trim((string) ($input['mode'] ?? 'chat'));
$message = trim((string) ($input['message'] ?? ''));
$history = $input['history'] ?? [];

$allowedCategories = [
    'Oli',
    'Ban',
    'Knalpot',
    'Aki',
    'Busi',
    'Filter Udara',
    'Rem',
    'Komponen Lain',
];

$isRecommendationMode = ($mode === 'vehicle_recommendation');
$category = trim((string) ($input['category'] ?? ''));
$subCategory = trim((string) ($input['sub_category'] ?? ''));
$vehicleInput = is_array($input['vehicle'] ?? null) ? $input['vehicle'] : [];

if ($isRecommendationMode) {
    if ($category === '' || !in_array($category, $allowedCategories, true)) {
        respond(400, [
            'success' => false,
            'message' => 'Kategori rekomendasi harus dipilih dari daftar preset yang tersedia.',
            'reply' => null,
        ]);
    }
    if (empty($vehicleInput)) {
        respond(400, [
            'success' => false,
            'message' => 'Informasi kendaraan wajib disertakan untuk rekomendasi AI.',
            'reply' => null,
        ]);
    }
} elseif ($message === '') {
    respond(400, [
        'success' => false,
        'message' => 'Message cannot be empty.',
        'reply' => null
    ]);
}

if (!is_array($history)) {
    $history = [];
}

$config = require __DIR__ . '/config.php';

$provider = $config['ai_provider'] ?? 'groq';
$model = $config['ai_model'] ?? 'openai/gpt-oss-120b';
$apiKey = $config['groq_api_key'] ?? '';

if ($provider !== 'groq') {
    respond(500, [
        'success' => false,
        'message' => 'Unsupported AI provider.',
        'reply' => null
    ]);
}

if ($apiKey === '') {
    respond(500, [
        'success' => false,
        'message' => 'Groq API key is not configured on the server.',
        'reply' => null
    ]);
}

$missingFields = [];
if ($isRecommendationMode) {
    $vBrand = trim((string) ($vehicleInput['brand'] ?? ''));
    $vModel = trim((string) ($vehicleInput['model'] ?? $vehicleInput['name'] ?? ''));
    $vYear = (int) ($vehicleInput['year'] ?? 0);
    $vType = trim((string) ($vehicleInput['vehicle_type'] ?? $vehicleInput['vehicleType'] ?? ''));
    $vEngine = trim((string) ($vehicleInput['engine_spec'] ?? $vehicleInput['engineSpec'] ?? ''));
    $vMileage = (int) ($vehicleInput['mileage'] ?? 0);

    if ($vBrand === '') $missingFields[] = 'Merek kendaraan';
    if ($vModel === '') $missingFields[] = 'Model kendaraan';
    if ($vYear <= 0) $missingFields[] = 'Tahun kendaraan';
    if ($vType === '') $missingFields[] = 'Jenis kendaraan (Mobil/Motor/dll)';
    if ($vEngine === '') $missingFields[] = 'Kapasitas atau spesifikasi mesin';

    $vehicleSummaryText = implode("\n", [
        '- Merek: ' . ($vBrand !== '' ? $vBrand : 'Tidak tersedia'),
        '- Model: ' . ($vModel !== '' ? $vModel : 'Tidak tersedia'),
        '- Tahun: ' . ($vYear > 0 ? (string) $vYear : 'Tidak tersedia'),
        '- Jenis Kendaraan: ' . ($vType !== '' ? $vType : 'Belum diisi'),
        '- Kapasitas / Spesifikasi Mesin: ' . ($vEngine !== '' ? $vEngine : 'Belum diisi'),
        '- Odometer Saat Ini: ' . ($vMileage > 0 ? $vMileage . ' km' : 'Belum tercatat'),
    ]);

    $catLabel = $subCategory !== '' ? "{$category} ({$subCategory})" : $category;

    $systemPrompt =
        'Kamu adalah DriveMate AI Vehicle Recommendation Engine. ' .
        'Tugasmu memberikan rekomendasi produk atau komponen otomotif yang AKURAT, JUJUR, dan TERSTRUKTUR dalam bahasa Indonesia ' .
        'berdasarkan SATU kendaraan pengguna yang diberikan saja. ' .
        "ATURAN KETAT:\n" .
        "1. Jangan pernah mengarang spesifikasi kendaraan yang tidak diberikan.\n" .
        "2. Jika informasi kendaraan belum lengkap (misalnya jenis kendaraan atau kapasitas/spesifikasi mesin belum diisi), " .
        "set needs_more_vehicle_info=true, jelaskan di missing_info_note bagian mana yang perlu dilengkapi pengguna, dan batasi rekomendasi pada tingkat yang aman/umum sambil menjelaskan keterbatasannya.\n" .
        "3. Jangan pernah menampilkan data produk atau klaim kompatibilitas yang tidak dapat diverifikasi sebagai fakta pasti; jika ada ketidakpastian ukuran/kecocokan varian, tuliskan secara jujur pada field uncertainty_note.\n" .
        "4. Berikan 2 sampai 3 alternatif rekomendasi produk nyata yang relevan dengan kategori {$catLabel} untuk perawatan maupun peningkatan kualitas/modifikasi yang aman.\n" .
        "5. Kembalikan HANYA JSON valid (tanpa teks tambahan di luar JSON) dengan skema tepat berikut:\n" .
        "{\n" .
        '  "summary": "Ringkasan singkat kesesuaian untuk kendaraan ini",' . "\n" .
        '  "needs_more_vehicle_info": true/false,' . "\n" .
        '  "missing_info_note": "Penjelasan jika data kendaraan belum lengkap, atau string kosong",' . "\n" .
        '  "recommendations": [' . "\n" .
        "    {\n" .
        '      "product_name": "Nama produk lengkap",' . "\n" .
        '      "brand": "Merek/Brand",' . "\n" .
        '      "specifications": "Spesifikasi teknis produk (viskositas/ukuran/kapasitas/material/standar)",' . "\n" .
        '      "vehicle_compatibility": "Penjelasan kesesuaian dengan kendaraan pengguna",' . "\n" .
        '      "pros": ["Kelebihan 1", "Kelebihan 2"],' . "\n" .
        '      "cons": ["Kekurangan 1", "Kekurangan 2"],' . "\n" .
        '      "recommendation_reason": "Alasan produk ini direkomendasikan",' . "\n" .
        '      "uncertainty_note": "Catatan ketidakpastian verifikasi jika ada, atau string kosong"' . "\n" .
        "    }\n" .
        "  ]\n" .
        '}';

    $userPrompt =
        "Kategori yang diminta: {$catLabel}\n" .
        "Data kendaraan pengguna:\n{$vehicleSummaryText}\n" .
        ($message !== '' ? "Konteks tambahan: {$message}\n" : '') .
        'Berikan 2-3 alternatif produk terbaik sesuai data kendaraan di atas dalam format JSON.';

    $messages = [
        ['role' => 'system', 'content' => $systemPrompt],
        ['role' => 'user', 'content' => $userPrompt],
    ];

    $payload = [
        'model' => $model,
        'messages' => $messages,
        'temperature' => 0.3,
        'max_tokens' => 2800,
        'stream' => false,
    ];
} else {
    $messages = [
        [
            'role' => 'system',
            'content' =>
                'Kamu adalah DriveMate AI, asisten yang membantu pengguna ' .
                'memahami masalah dan perawatan kendaraan bermotor. ' .
                'Jawab dalam bahasa Indonesia dengan jelas, praktis, dan aman. ' .
                'Utamakan topik kendaraan, perawatan, diagnosis awal, dan ' .
                'keselamatan berkendara. Jika masalah berpotensi membahayakan, ' .
                'sarankan pengguna menghentikan penggunaan kendaraan dan ' .
                'meminta bantuan mekanik yang kompeten.'
        ]
    ];

    // Keep only valid conversation history entries.
    foreach (array_slice($history, -10) as $item) {
        if (!is_array($item)) {
            continue;
        }

        $role = $item['role'] ?? '';
        $content = trim((string) ($item['content'] ?? ''));

        if (
            in_array($role, ['user', 'assistant'], true) &&
            $content !== ''
        ) {
            $messages[] = [
                'role' => $role,
                'content' => $content
            ];
        }
    }

    $messages[] = [
        'role' => 'user',
        'content' => $message
    ];

    $payload = [
        'model' => $model,
        'messages' => $messages,
        'temperature' => 0.4,
        'max_tokens' => 1200,
        'stream' => false
    ];
}

$ch = curl_init(
    'https://api.groq.com/openai/v1/chat/completions'
);

curl_setopt_array($ch, [
    CURLOPT_POST => true,
    CURLOPT_RETURNTRANSFER => true,
    CURLOPT_CONNECTTIMEOUT => 15,
    CURLOPT_TIMEOUT => 60,
    CURLOPT_HTTPHEADER => [
        'Content-Type: application/json',
        'Authorization: Bearer ' . $apiKey
    ],
    CURLOPT_POSTFIELDS => json_encode(
        $payload,
        JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES
    ),
    CURLOPT_HTTP_VERSION => CURL_HTTP_VERSION_1_1,
    CURLOPT_USERAGENT => 'DriveMate/1.0'
]);

$response = curl_exec($ch);
$curlError = curl_error($ch);
$curlErrno = curl_errno($ch);
$httpCode = (int) curl_getinfo($ch, CURLINFO_HTTP_CODE);

curl_close($ch);

$durationMs = (int) round(
    (microtime(true) - $startTime) * 1000
);

if ($response === false) {
    error_log(
        'DriveMate Groq cURL error: ' .
        $curlErrno . ' - ' . $curlError
    );

    respond(502, [
        'success' => false,
        'message' => 'Tidak dapat menghubungi layanan AI.',
        'reply' => null,
        'diagnostic' => [
            'provider' => 'groq',
            'model' => $model,
            'http_code' => $httpCode,
            'curl_errno' => $curlErrno,
            'failure_type' => 'curl_error',
            'duration_ms' => $durationMs
        ]
    ]);
}

$result = json_decode($response, true);

if ($httpCode < 200 || $httpCode >= 300) {
    // Log only a generic error category, never the API key.
    $failureType = 'provider_error';

    if ($httpCode === 401 || $httpCode === 403) {
        $failureType = 'authentication_error';
    } elseif ($httpCode === 429) {
        $failureType = 'rate_limit';
    }

    error_log(
        'DriveMate Groq request failed. HTTP status: ' . $httpCode
    );

    respond(502, [
        'success' => false,
        'message' => 'Layanan AI gagal memproses permintaan.',
        'reply' => null,
        'diagnostic' => [
            'provider' => 'groq',
            'model' => $model,
            'http_code' => $httpCode,
            'curl_errno' => 0,
            'failure_type' => $failureType,
            'duration_ms' => $durationMs
        ]
    ]);
}

$reply = trim(
    (string) ($result['choices'][0]['message']['content'] ?? '')
);

if ($reply === '') {
    respond(502, [
        'success' => false,
        'message' => 'Layanan AI tidak mengembalikan jawaban.',
        'reply' => null,
        'diagnostic' => [
            'provider' => 'groq',
            'model' => $model,
            'http_code' => $httpCode,
            'curl_errno' => 0,
            'failure_type' => 'empty_response',
            'duration_ms' => $durationMs
        ]
    ]);
}

if ($isRecommendationMode) {
    $cleaned = $reply;
    if (preg_match('/```(?:json)?\s*(\{.*\})\s*```/s', $reply, $matches) === 1) {
        $cleaned = $matches[1];
    } else {
        $firstBrace = strpos($reply, '{');
        $lastBrace = strrpos($reply, '}');
        if ($firstBrace !== false && $lastBrace !== false && $lastBrace > $firstBrace) {
            $cleaned = substr($reply, $firstBrace, $lastBrace - $firstBrace + 1);
        }
    }

    $parsedRec = json_decode($cleaned, true);
    if (!is_array($parsedRec) || !isset($parsedRec['recommendations']) || !is_array($parsedRec['recommendations'])) {
        respond(502, [
            'success' => false,
            'message' => 'Format hasil rekomendasi AI tidak valid. Silakan coba ulang.',
            'reply' => $reply,
            'diagnostic' => [
                'provider' => 'groq',
                'model' => $model,
                'http_code' => $httpCode,
                'curl_errno' => 0,
                'failure_type' => 'invalid_recommendation_json',
                'duration_ms' => $durationMs,
            ],
        ]);
    }

    $normalizedItems = [];
    foreach ($parsedRec['recommendations'] as $item) {
        if (!is_array($item)) continue;
        $pName = trim((string) ($item['product_name'] ?? ''));
        if ($pName === '') continue;

        $toList = static function ($val): array {
            if (is_array($val)) {
                return array_values(array_filter(array_map(
                    static fn($v) => trim((string) $v),
                    $val
                ), static fn($v) => $v !== ''));
            }
            $str = trim((string) $val);
            return $str !== '' ? [$str] : [];
        };

        $normalizedItems[] = [
            'product_name' => $pName,
            'brand' => trim((string) ($item['brand'] ?? '-')) ?: '-',
            'specifications' => trim((string) ($item['specifications'] ?? 'Spesifikasi belum tersedia')),
            'vehicle_compatibility' => trim((string) ($item['vehicle_compatibility'] ?? 'Periksa kesesuaian varian kendaraan sebelum membeli.')),
            'pros' => $toList($item['pros'] ?? []),
            'cons' => $toList($item['cons'] ?? []),
            'recommendation_reason' => trim((string) ($item['recommendation_reason'] ?? '')),
            'uncertainty_note' => trim((string) ($item['uncertainty_note'] ?? '')),
        ];
    }

    if (empty($normalizedItems)) {
        respond(502, [
            'success' => false,
            'message' => 'AI tidak menghasilkan daftar rekomendasi produk yang valid.',
            'reply' => $reply,
            'diagnostic' => [
                'provider' => 'groq',
                'model' => $model,
                'http_code' => $httpCode,
                'curl_errno' => 0,
                'failure_type' => 'empty_recommendations',
                'duration_ms' => $durationMs,
            ],
        ]);
    }

    $needsMoreInfo = !empty($missingFields) || !empty($parsedRec['needs_more_vehicle_info']);
    $missingNote = trim((string) ($parsedRec['missing_info_note'] ?? ''));
    if (!empty($missingFields) && $missingNote === '') {
        $missingNote = 'Informasi kendaraan belum lengkap (' . implode(', ', $missingFields) . '). '
            . 'Lengkapi data kendaraan untuk rekomendasi yang lebih spesifik.';
    }

    respond(200, [
        'success' => true,
        'reply' => trim((string) ($parsedRec['summary'] ?? $reply)),
        'recommendations_data' => [
            'summary' => trim((string) ($parsedRec['summary'] ?? '')),
            'needs_more_vehicle_info' => $needsMoreInfo,
            'missing_info_note' => $missingNote,
            'recommendations' => $normalizedItems,
        ],
        'diagnostic' => [
            'provider' => 'groq',
            'model' => $model,
            'http_code' => $httpCode,
            'curl_errno' => 0,
            'failure_type' => null,
            'duration_ms' => $durationMs,
        ],
    ]);
}

respond(200, [
    'success' => true,
    'reply' => $reply,
    'diagnostic' => [
        'provider' => 'groq',
        'model' => $model,
        'http_code' => $httpCode,
        'curl_errno' => 0,
        'failure_type' => null,
        'duration_ms' => $durationMs
    ]
]);
