import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'app_data_root.dart';
import '../core/brand.dart';
import '../core/local_crypto.dart';
import 'local_storage_service.dart';

/// Xodimlar ilova qulfi (PIN-kod) ma'lumotlarini lokal xotirada saqlash.
/// Android, Windows va Vebda doimiy va ishonchli saqlanadi.
class LocalSecurityStore {
  static const String _prefKey = Brand.securityPrefKey;

  static File? _getDesktopFile() {
    if (kIsWeb) return null;
    try {
      final appData = appDataRoot();
      final dir = Directory('$appData/${Brand.storageFolder}');
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      return File('${dir.path}/app_security.json');
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _readData() {
    try {
      String? raw = LocalStorageService.getString(_prefKey);
      if (raw == null || raw.trim().isEmpty) {
        final f = _getDesktopFile();
        if (f != null && f.existsSync()) {
          raw = f.readAsStringSync();
          if (raw.trim().isNotEmpty) {
            LocalStorageService.setString(_prefKey, raw);
          }
        }
      }
      if (raw == null || raw.trim().isEmpty) return {};
      final text = LocalCrypto.unsealText(raw);
      if (text == null || text.trim().isEmpty) return {};
      return jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  static void _writeData(Map<String, dynamic> data) {
    try {
      final sealed = LocalCrypto.sealText(jsonEncode(data));
      LocalStorageService.setString(_prefKey, sealed);
      final f = _getDesktopFile();
      if (f != null) {
        f.writeAsStringSync(sealed);
      }
    } catch (_) {}
  }

  /// Foydalanuvchi maxsus PIN kod o'rnatganligini tekshirish
  static bool hasCustomPin(int userId) {
    final data = _readData();
    final pins = data['pins'] as Map<String, dynamic>?;
    if (pins == null) return false;
    final userMap = pins['$userId'] as Map<String, dynamic>?;
    if (userMap == null) return false;
    final hash = userMap['pin_hash'] as String?;
    if (hash != null && hash.startsWith('s256\$')) return true;
    final legacyPin = userMap['pin'] as String?;
    return legacyPin != null && legacyPin.trim().length >= 4;
  }

  /// Foydalanuvchi PIN kodi mavjudmi (har doim kamida standart 1234 mavjud)
  static bool hasPin(int userId) => true;

  static int remainingLockSeconds(int userId) {
    final data = _readData();
    final locks = data['locks'] as Map<String, dynamic>?;
    final row = locks?['$userId'] as Map<String, dynamic>?;
    if (row == null) return 0;
    final untilMs = (row['locked_until_ms'] as num?)?.toInt() ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (untilMs <= nowMs) return 0;
    return ((untilMs - nowMs) / 1000).ceil();
  }

  static int failedAttempts(int userId) {
    final data = _readData();
    final locks = data['locks'] as Map<String, dynamic>?;
    final row = locks?['$userId'] as Map<String, dynamic>?;
    return (row?['failed_attempts'] as num?)?.toInt() ?? 0;
  }

  static void _recordFailedPinAttempt(int userId) {
    final data = _readData();
    final locks = (data['locks'] as Map<String, dynamic>?) ?? {};
    final row = (locks['$userId'] as Map<String, dynamic>?) ?? {};
    final count = ((row['failed_attempts'] as num?)?.toInt() ?? 0) + 1;
    var lockedUntilMs = (row['locked_until_ms'] as num?)?.toInt() ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (count >= 10) {
      lockedUntilMs = nowMs + 300 * 1000;
    } else if (count >= 5 && count % 5 == 0) {
      lockedUntilMs = nowMs + 60 * 1000;
    }
    locks['$userId'] = {
      'failed_attempts': count,
      'locked_until_ms': lockedUntilMs,
    };
    data['locks'] = locks;
    _writeData(data);
  }

  static void _clearFailedPinAttempts(int userId) {
    final data = _readData();
    final locks = data['locks'] as Map<String, dynamic>?;
    if (locks != null && locks.containsKey('$userId')) {
      locks.remove('$userId');
      data['locks'] = locks;
      _writeData(data);
    }
  }

  /// Kiritilgan PIN kodni tekshirish (xeshlangan holda; brute-force kutish cheklovi bilan)
  static bool verifyPin(int userId, String enteredPin) {
    if (remainingLockSeconds(userId) > 0) return false;
    final candidate = enteredPin.trim();
    if (candidate.isEmpty) return false;
    final data = _readData();
    final pins = data['pins'] as Map<String, dynamic>?;
    final userMap = pins?['$userId'] as Map<String, dynamic>?;
    var ok = false;
    if (userMap != null) {
      final hash = userMap['pin_hash'] as String?;
      if (hash != null && hash.startsWith('s256\$')) {
        ok = LocalCrypto.verifyPinHash(candidate, hash);
      } else {
        final legacyPin = userMap['pin'] as String?;
        if (legacyPin != null && legacyPin.trim().length >= 4) {
          ok = LocalCrypto.constantTimeEquals(
            utf8.encode(legacyPin.trim()),
            utf8.encode(candidate),
          );
          if (ok) {
            // Eski ochiq matnli PIN ni darhol xeshga ko'chirish
            savePin(
              userId: userId,
              pin: candidate,
              enabled: (userMap['enabled'] as bool?) ?? true,
            );
          }
        }
      }
    } else {
      ok = candidate == '1234';
    }
    if (ok) {
      _clearFailedPinAttempts(userId);
    } else {
      _recordFailedPinAttempt(userId);
    }
    return ok;
  }

  /// Ilova qulfi faolligini tekshirish (har doim faol)
  static bool isLockEnabled(int userId) {
    final data = _readData();
    final pins = data['pins'] as Map<String, dynamic>?;
    if (pins != null) {
      final userMap = pins['$userId'] as Map<String, dynamic>?;
      if (userMap != null) {
        final enabled = userMap['enabled'] as bool?;
        if (enabled != null) return enabled;
      }
    }
    return true; // Standart: 4 talik PIN kod bilan himoyalangan
  }

  /// Yangi PIN kodni faqat xesh ko'rinishida saqlash (ochiq matn yozilmaydi)
  static void savePin({required int userId, required String pin, bool enabled = true}) {
    final data = _readData();
    final pins = (data['pins'] as Map<String, dynamic>?) ?? {};
    pins['$userId'] = {
      'pin_hash': LocalCrypto.hashPin(pin.trim()),
      'enabled': enabled,
      'updated_at': DateTime.now().toIso8601String(),
    };
    data['pins'] = pins;
    final locks = data['locks'] as Map<String, dynamic>?;
    if (locks != null) {
      locks.remove('$userId');
      data['locks'] = locks;
    }
    _writeData(data);
  }

  /// Qulfni vaqtincha yoqish yoki o'chirish
  static void setLockEnabled({required int userId, required bool enabled}) {
    final data = _readData();
    final pins = (data['pins'] as Map<String, dynamic>?) ?? {};
    final userMap = pins['$userId'] as Map<String, dynamic>? ?? {};
    userMap['enabled'] = enabled;
    userMap['updated_at'] = DateTime.now().toIso8601String();
    pins['$userId'] = userMap;
    data['pins'] = pins;
    _writeData(data);
  }

  /// PIN kodni o'chirish (standart 1234 ga qaytarish)
  static void removePin(int userId) {
    final data = _readData();
    var changed = false;
    final pins = data['pins'] as Map<String, dynamic>?;
    if (pins != null && pins.containsKey('$userId')) {
      pins.remove('$userId');
      data['pins'] = pins;
      changed = true;
    }
    final locks = data['locks'] as Map<String, dynamic>?;
    if (locks != null && locks.containsKey('$userId')) {
      locks.remove('$userId');
      data['locks'] = locks;
      changed = true;
    }
    if (changed) {
      _writeData(data);
    }
  }
}
