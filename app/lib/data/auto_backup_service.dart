import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../core/config.dart';
import '../core/brand.dart';
import '../core/local_crypto.dart';
import 'local_storage_service.dart';
import 'repository_factory.dart';

/// Kompyuterga (Windows) kunlik avtomatik zaxira.
///
/// Yoqilgan bo'lsa, har kuni ilovaga birinchi kirilganda serverdagi barcha ma'lumotlar (savdo,
/// qarz, ombor, ...) yangi alohida .sql faylga yoziladi: kuniga bitta fayl, eskilariga
/// tegilmaydi. Internet bo'lmasa, shu kuni birinchi imkoniyatda olinadi.
///
/// Admin yoqqanda server shu kompyuterga faqat zaxira olishga yaraydigan token beradi,
/// shuning uchun keyin kassir kirganda ham saqlanadi.
class AutoBackupService extends ChangeNotifier {
  AutoBackupService({
    Future<List<int>> Function()? download,
    Future<String> Function()? requestToken,
    Future<String> Function()? defaultFolder,
    DateTime Function()? now,
  })  : _requestToken = requestToken ?? _tokenFromServer,
        _defaultFolder = defaultFolder ?? _documentsFolder,
        _now = now ?? DateTime.now {
    _download = download ?? _downloadFromServer;
  }

  static final AutoBackupService instance = AutoBackupService();

  static const _kEnabled = 'auto_backup_enabled_v1';
  static const _kFolder = 'auto_backup_folder_v1';
  static const _kToken = 'auto_backup_token_v1';
  static const _kLastAuto = 'auto_backup_last_v1';
  static const _completeMark = '-- Zaxiralash muvaffaqiyatli yakunlandi!';
  static const _signatureMark = '-- HMAC-SHA256: ';
  static const _retryAfter = Duration(minutes: 5);

  late final Future<List<int>> Function() _download;
  final Future<String> Function() _requestToken;
  final Future<String> Function() _defaultFolder;
  final DateTime Function() _now;

  Timer? _timer;
  DateTime? _lastFailure;
  bool _busy = false;
  bool _signedIn = false;
  bool _adminSession = false;
  String? _lastError;

  /// Avtomatik zaxira olinmay qolganda bir marta chaqiriladi (har qayta urinishda emas).
  void Function(String message)? onFailure;

  static bool get isSupported => !kIsWeb && Platform.isWindows;

  bool get enabled => LocalStorageService.getBool(_kEnabled) ?? false;
  bool get busy => _busy;
  String? get lastError => _lastError;
  DateTime? get lastAutoBackup =>
      DateTime.tryParse(LocalStorageService.getString(_kLastAuto) ?? '');

  Future<String> folder() async {
    final saved = LocalStorageService.getString(_kFolder);
    if (saved != null && saved.isNotEmpty) return saved;
    return _defaultFolder();
  }

  Future<void> setFolder(String path) async {
    await LocalStorageService.setString(_kFolder, path);
    notifyListeners();
  }

  String? get _deviceToken {
    final raw = LocalStorageService.getString(_kToken);
    return raw == null ? null : LocalCrypto.unsealText(raw);
  }

  bool get hasDeviceToken => _deviceToken?.isNotEmpty ?? false;

  Future<void> _renewDeviceToken() async {
    final token = await _requestToken();
    await LocalStorageService.setString(_kToken, LocalCrypto.sealText(token));
  }

  /// Xodim kirganda: bugun hali saqlanmagan bo'lsa, zaxira olinadi.
  /// Admin yoki master kirsa, kompyuter ruxsati ham yangilanadi (muddati 1 yil).
  Future<void> userSignedIn({required bool admin}) async {
    _signedIn = true;
    _adminSession = admin;
    if (!isSupported || !enabled) return;
    if (admin) {
      try {
        await _renewDeviceToken();
      } catch (_) {
        // Eski token ishlayveradi; u ham yaroqsiz bo'lsa, zaxira paytida xabar beriladi
      }
    }
    _lastFailure = null;
    await checkNow();
  }

  void userSignedOut() {
    _signedIn = false;
    _adminSession = false;
  }

  /// Yoqilganda, bugun hali saqlanmagan bo'lsa, zaxira darhol olinadi.
  Future<void> setEnabled(bool value) async {
    if (value) {
      try {
        await _renewDeviceToken();
      } catch (e) {
        _lastError =
            'Yoqilmadi: ${e.toString().replaceFirst('Exception: ', '')}';
        notifyListeners();
        return;
      }
    } else {
      await LocalStorageService.remove(_kToken);
    }
    await LocalStorageService.setBool(_kEnabled, value);
    _lastError = null;
    _lastFailure = null;
    notifyListeners();
    if (value) await checkNow();
  }

  /// Bugun avtomatik zaxira hali olinmagan bo'lsa true.
  bool get isDue {
    if (!enabled) return false;
    final now = _now();
    final midnight = DateTime(now.year, now.month, now.day);
    final last = lastAutoBackup;
    return last == null || last.isBefore(midnight);
  }

  void start() {
    if (!isSupported) return;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => checkNow());
    checkNow();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> checkNow() async {
    if (_busy || !_signedIn || !isDue) return;
    final failed = _lastFailure;
    if (failed != null && _now().difference(failed).abs() < _retryAfter) return;
    final startedAt = _now();
    try {
      await _save('avto');
      await LocalStorageService.setString(
          _kLastAuto, startedAt.toIso8601String());
      _lastFailure = null;
    } catch (e) {
      final first = _lastFailure == null;
      _lastFailure = _now();
      if (first) onFailure?.call('Avtomatik zaxira olinmadi: $e');
    }
    notifyListeners();
  }

  /// Qo'lda saqlash: shu papkada yangi fayl yaratadi va uning yo'lini qaytaradi.
  Future<String> saveManually() => _save('qolda');

  Future<String> _save(String kind) async {
    if (_busy) throw Exception('Zaxira hozir olinmoqda, biroz kuting.');
    _busy = true;
    notifyListeners();
    try {
      final bytes = await _download();
      final tail = utf8.decode(
          bytes.sublist(bytes.length > 1000 ? bytes.length - 1000 : 0),
          allowMalformed: true);
      if (!tail.contains(_completeMark) || !tail.contains(_signatureMark)) {
        throw Exception('Serverdan to‘liq bo‘lmagan zaxira keldi.');
      }

      final dir = Directory(await folder());
      await dir.create(recursive: true);
      final base = 'Kafel_${_stamp(_now())}_$kind';
      var file = File('${dir.path}${Platform.pathSeparator}$base.sql');
      for (var i = 2; await file.exists(); i++) {
        file = File('${dir.path}${Platform.pathSeparator}${base}_$i.sql');
      }
      // Avval vaqtinchalik faylga: yozish uzilsa, chala fayl .sql bo'lib qolmaydi
      final part = File('${file.path}.part');
      await part.writeAsBytes(bytes, flush: true);
      await part.rename(file.path);
      _lastError = null;
      return file.path;
    } catch (e) {
      _lastError = e.toString().replaceFirst('Exception: ', '');
      throw Exception(_lastError);
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  static String _stamp(DateTime t) {
    String p(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${p(t.month)}-${p(t.day)}_${p(t.hour)}-${p(t.minute)}-${p(t.second)}';
  }

  static Future<String> _documentsFolder() async {
    final docs = await getApplicationDocumentsDirectory();
    return '${docs.path}${Platform.pathSeparator}${Brand.companyShortName} zaxira';
  }

  static Future<String> _tokenFromServer() async {
    final res = await appApiClient.post('/backup/device-token');
    return (res as Map)['token'] as String;
  }

  Future<List<int>> _downloadFromServer() async {
    final device = _deviceToken;
    if (device != null && device.isNotEmpty) {
      final res = await _fetch('/backup/auto', device);
      if (res.statusCode == 200) return res.bodyBytes;
      if (res.statusCode != 401) {
        throw Exception('Server xatosi (${res.statusCode}).');
      }
    }
    if (!_adminSession) {
      throw Exception('Ruxsat eskirgan. Admin bir marta kirishi kerak.');
    }
    // Oddiy so'rov muddati o'tgan tokenni yangilab oladi
    await appApiClient.get('/auth/me');
    final res = await _fetch('/backup/sql', appApiClient.token ?? '');
    if (res.statusCode != 200) {
      throw Exception('Server xatosi (${res.statusCode}).');
    }
    return res.bodyBytes;
  }

  static Future<http.Response> _fetch(String path, String token) async {
    try {
      return await http.get(
        Uri.parse('${AppConfig.apiBaseUrl}$path'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(minutes: 3));
    } catch (_) {
      throw Exception('Serverga ulanib bo‘lmadi. Internetni tekshiring.');
    }
  }
}
