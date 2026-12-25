import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/repositories.dart';
import '../data/work_state_store.dart';
import '../domain/models.dart';
import 'app_lock_controller.dart';

class AuthController extends ChangeNotifier {
  AuthController(this._repo) {
    _repo.onUnauthorized = (msg) => forceLogout(msg);
    tryRestoreSession();
  }
  final AuthRepository _repo;

  AppUser? user;
  bool loading = true;
  bool _verifying = false;
  String? error;

  Future<void> tryRestoreSession() async {
    try {
      final restored = await _repo.tryRestoreSession();
      if (restored != null &&
          (!restored.isActive || !restored.canLogin || restored.isArchived)) {
        await _repo.logout();
        user = null;
        error = 'Hisobingiz bloklangan yoki faol emas. Qayta kiring.';
      } else {
        user = restored;
      }
    } catch (_) {}
    loading = false;
    notifyListeners();
  }

  Future<void> login(String username, String password, [Role? role]) async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      user = await _repo.login(username, password, role);
    } catch (e) {
      error = e.toString();
    }
    loading = false;
    notifyListeners();
  }

  /// Faol sessiyani serverda tekshirish (admin bloklaganda darhol chiqarish uchun).
  Future<void> verifySession() async {
    if (user == null || _verifying) return;
    _verifying = true;
    try {
      final fresh = await _repo.checkSession();
      if (user == null) return;
      if (fresh == null ||
          !fresh.isActive ||
          !fresh.canLogin ||
          fresh.isArchived) {
        forceLogout('Hisobingiz admin tomonidan bloklangan. Qayta kiring.');
        return;
      }
      if (fresh.role != user!.role || fresh.fullName != user!.fullName) {
        user = fresh;
        notifyListeners();
      }
    } catch (_) {
      // Tarmoq vaqtincha uzilsa ishlayotgan xodim chiqarib yuborilmaydi
    } finally {
      _verifying = false;
    }
  }

  /// Bloklangan yoki sessiyasi bekor qilingan xodimni darhol login oynasiga qaytarish.
  void forceLogout([String? reason]) {
    final prev = user;
    if (prev == null) return;
    WorkStateStore.clearAll(prev.id);
    unawaited(_repo.logout());
    user = null;
    loading = false;
    error = (reason != null && reason.trim().isNotEmpty)
        ? reason
        : 'Hisobingiz bloklangan yoki faol emas. Qayta kiring.';
    try {
      rootNavigatorKey.currentState?.popUntil((route) => route.isFirst);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> logout() async {
    if (user != null) {
      WorkStateStore.clearAll(user!.id);
    }
    await _repo.logout();
    user = null;
    error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _repo.onUnauthorized = null;
    super.dispose();
  }
}
