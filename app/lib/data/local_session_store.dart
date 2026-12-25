import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'app_data_root.dart';
import '../domain/models.dart';
import '../core/brand.dart';
import '../core/local_crypto.dart';
import 'local_storage_service.dart';

/// Foydalanuvchi sessiyasini shifrlangan lokal xotirada saqlash.
/// Android, Windows (DPAPI) va Vebda autentifikatsiya qilingan shifrda saqlanadi.
class LocalSessionStore {
  static const String _prefKey = Brand.sessionPrefKey;

  static File? _getDesktopFile() {
    if (kIsWeb) return null;
    try {
      final appData = appDataRoot();
      final dir = Directory('$appData/${Brand.storageFolder}');
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      return File('${dir.path}/session.json');
    } catch (_) {
      return null;
    }
  }

  static void saveSession({
    required String token,
    String? refreshToken,
    required AppUser user,
  }) {
    try {
      final data = {
        'token': token,
        if (refreshToken != null && refreshToken.isNotEmpty)
          'refresh_token': refreshToken,
        'user': user.toJson(),
        'saved_at': DateTime.now().toIso8601String(),
      };
      final sealedStr = LocalCrypto.sealText(jsonEncode(data));

      // 1. SharedPreferences orqali doimiy saqlash (Android, Web, Windows)
      LocalStorageService.setString(_prefKey, sealedStr);

      // 2. Desktop (Windows) uchun faylga shifrlangan zaxira nusxa saqlash
      final f = _getDesktopFile();
      if (f != null) {
        f.writeAsStringSync(sealedStr);
      }
    } catch (_) {}
  }

  static ({String token, String? refreshToken, AppUser user})? loadSession() {
    try {
      // 1. Avval SharedPreferences'dan o'qish
      String? raw = LocalStorageService.getString(_prefKey);

      // 2. Agar bo'lmasa, desktop fayldan tekshirish
      if (raw == null || raw.trim().isEmpty) {
        final f = _getDesktopFile();
        if (f != null && f.existsSync()) {
          raw = f.readAsStringSync();
          if (raw.trim().isNotEmpty) {
            LocalStorageService.setString(_prefKey, raw);
          }
        }
      }

      if (raw == null || raw.trim().isEmpty) return null;
      final text = LocalCrypto.unsealText(raw);
      if (text == null || text.trim().isEmpty) return null;

      final data = jsonDecode(text) as Map<String, dynamic>;
      final token = data['token'] as String?;
      final refreshToken = data['refresh_token'] as String?;
      final userMap = data['user'] as Map<String, dynamic>?;
      if (token != null && token.isNotEmpty && userMap != null) {
        final user = AppUser.fromJson(userMap);
        if (!LocalCrypto.isSealed(raw)) {
          // Eski ochiq matnli sessiyani darhol shifrlangan formatga ko'chirish
          saveSession(token: token, refreshToken: refreshToken, user: user);
        }
        return (token: token, refreshToken: refreshToken, user: user);
      }
    } catch (_) {}
    return null;
  }

  static void clearSession() {
    try {
      LocalStorageService.remove(_prefKey);
      final f = _getDesktopFile();
      if (f != null && f.existsSync()) {
        f.deleteSync();
      }
    } catch (_) {}
  }
}
