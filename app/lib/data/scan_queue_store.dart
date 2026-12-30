import 'dart:convert';

import '../core/local_crypto.dart';
import 'local_storage_service.dart';

/// Eshikdagi kompyuter internetsiz qolganda skanlar shu navbatda (shifrlangan) saqlanadi va
/// internet kelishi bilan asl skan vaqti bilan, tartib bo'yicha serverga yuboriladi.
/// Ilova yopilib qayta ochilsa ham navbat yo'qolmaydi.
class PendingScan {
  final String id;
  final String code;
  final DateTime scannedAt;
  const PendingScan({required this.id, required this.code, required this.scannedAt});

  Map<String, dynamic> toJson() =>
      {'id': id, 'code': code, 'scanned_at': scannedAt.toUtc().toIso8601String()};

  factory PendingScan.fromJson(Map<String, dynamic> j) => PendingScan(
        id: (j['id'] ?? '').toString(),
        code: (j['code'] ?? '').toString(),
        scannedAt: DateTime.tryParse((j['scanned_at'] ?? '').toString()) ?? DateTime.now(),
      );
}

class ScanQueueStore {
  static const _key = 'kiosk_scan_queue_v1';

  static List<PendingScan> load() {
    final raw = LocalStorageService.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    final text = LocalCrypto.unsealText(raw);
    if (text == null || text.isEmpty) return [];
    try {
      return (jsonDecode(text) as List)
          .map((e) => PendingScan.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<PendingScan> items) => LocalStorageService.setString(
      _key, LocalCrypto.sealText(jsonEncode(items.map((e) => e.toJson()).toList())));

  static Future<void> add(PendingScan s) => save([...load(), s]);
}
