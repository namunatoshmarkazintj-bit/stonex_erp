import 'dart:convert';

import '../data/local_storage_service.dart';
import 'local_crypto.dart';

/// Xodim telefonidagi kirish QR kodi — internetsiz ham ishlaydi.
/// Telefon serverdan bir marta kalit oladi (shifrlangan holda saqlanadi), keyin har 15 soniyada
/// kodni o'zi hosil qiladi: NKX4-{id}-{qadam}-{HMAC-SHA256(kalit, "id:qadam:15")[:24]}, qadam = epoch // 15.
/// Server xuddi shunday hisoblab tekshiradi; har bir kod faqat bir marta ishlaydi.
class EntryQr {
  static const int step = 15;
  static String _prefKey(int userId) => 'entry_qr_key_v1_$userId';

  static int stepOf(DateTime t) => (t.toUtc().millisecondsSinceEpoch ~/ 1000) ~/ step;

  static int secondsLeft(DateTime t) => step - (t.toUtc().millisecondsSinceEpoch ~/ 1000) % step;

  static String code({required int userId, required String key, required DateTime at}) {
    final st = stepOf(at);
    final mac = LocalCrypto.hmacSha256(utf8.encode(key), utf8.encode('$userId:$st:$step'));
    final hex = mac.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return 'NKX4-$userId-$st-${hex.substring(0, 24)}';
  }

  static String? cachedKey(int userId) {
    final raw = LocalStorageService.getString(_prefKey(userId));
    if (raw == null || raw.isEmpty) return null;
    return LocalCrypto.unsealText(raw);
  }

  static Future<void> saveKey(int userId, String key) =>
      LocalStorageService.setString(_prefKey(userId), LocalCrypto.sealText(key));
}
