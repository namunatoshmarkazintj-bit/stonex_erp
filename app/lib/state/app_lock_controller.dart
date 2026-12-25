import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/local_security_store.dart';
import '../data/work_state_store.dart';
import '../domain/models.dart';

/// Ilovaning asosiy navigatsiya kaliti (dialoglarni boshqarish uchun)
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// Ilova qulfi (PIN-kod) holatini boshqarish va ilova fon rejimiga o'tganda yoki fokus yo'qolganda
/// zudlik bilan avtomatik qulflash hamda 30 daqiqalik ish holatini nazorat qilish.
class AppLockController extends ChangeNotifier with WidgetsBindingObserver {
  AppLockController({this.inactiveDebounce = const Duration(milliseconds: 1500)}) {
    WidgetsBinding.instance.addObserver(this);
  }

  final Duration inactiveDebounce;
  AppUser? _currentUser;
  bool _isLocked = false;
  bool _initialized = false;
  int _unlockCount = 0;
  bool _lastUnlockWithin30Min = false;
  Timer? _inactiveTimer;

  AppUser? get currentUser => _currentUser;
  bool get isLocked => _isLocked;
  bool get hasPin => _currentUser != null && LocalSecurityStore.hasPin(_currentUser!.id);
  bool get isLockEnabled => _currentUser != null && LocalSecurityStore.isLockEnabled(_currentUser!.id);
  int get remainingLockSeconds =>
      _currentUser == null ? 0 : LocalSecurityStore.remainingLockSeconds(_currentUser!.id);
  int get unlockCount => _unlockCount;
  bool get lastUnlockWithin30Min => _lastUnlockWithin30Min;

  /// Foydalanuvchi ma'lumotlarini sinxronlash (login / logout yoki startda)
  void syncUser(AppUser? user) {
    if (_currentUser?.id == user?.id && _initialized) {
      _currentUser = user;
      return;
    }
    _currentUser = user;
    if (user != null) {
      // Dastur qayta ochilganda har safar PIN-kod so'ralishi shart:
      _isLocked = true;
    } else {
      _isLocked = false;
    }
    _initialized = true;
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final isWindows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    if (isWindows) {
      // Windows'da boshqa oyna, chop etish (print) yoki sozlamalar ochilganda
      // ilova qulflanib qolmasligi uchun faqat ilova yopilganda (detached) vaqt saqlanadi;
      // qaytadan ochilganda (syncUser) PIN-kod so'raladi.
      if (state == AppLifecycleState.detached && _currentUser != null && isLockEnabled) {
        WorkStateStore.recordActiveTime(_currentUser!.id);
      }
      return;
    }

    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _inactiveTimer?.cancel();
      if (_currentUser != null && isLockEnabled) {
        WorkStateStore.recordActiveTime(_currentUser!.id);
        _isLocked = true;
        notifyListeners();
      }
    } else if (state == AppLifecycleState.inactive) {
      // Skrinshot (Win+Shift+S), video yozish, tizim tezkor tugmalari paytida
      // dastur birdaniga qulflanib xalaqit bermasligi uchun himoya vaqti beriladi:
      if (inactiveDebounce == Duration.zero) {
        if (_currentUser != null && isLockEnabled) {
          WorkStateStore.recordActiveTime(_currentUser!.id);
          _isLocked = true;
          notifyListeners();
        }
      } else {
        _inactiveTimer?.cancel();
        _inactiveTimer = Timer(inactiveDebounce, () {
          if (_currentUser != null && isLockEnabled) {
            WorkStateStore.recordActiveTime(_currentUser!.id);
            _isLocked = true;
            notifyListeners();
          }
        });
      }
    } else if (state == AppLifecycleState.resumed) {
      // Skrinshot yoki tezkor tugmadan so'ng darhol ilovaga qaytilsa, qulflash bekor bo'ladi:
      _inactiveTimer?.cancel();
    }
  }

  /// PIN kodni tekshirish va qulfni ochish
  bool unlock(String enteredPin) {
    if (_currentUser == null) return false;
    if (LocalSecurityStore.verifyPin(_currentUser!.id, enteredPin)) {
      _completeUnlock();
      return true;
    }
    return false;
  }

  /// Telefonda barmoq izi yoki yuz orqali tasdiqlangandan keyin qulfni ochish
  bool unlockWithBiometrics() {
    if (_currentUser == null) return false;
    _completeUnlock();
    return true;
  }

  void _completeUnlock() {
    final isWithin = WorkStateStore.isWithin30Minutes(_currentUser!.id);
    _lastUnlockWithin30Min = isWithin;
    if (!isWithin) {
      // 30 daqiqadan oshgan bo'lsa, ochiq modal dialoglarni yopamiz
      try {
        rootNavigatorKey.currentState?.popUntil((route) => route.isFirst);
      } catch (_) {}
      // vaqtinchalik to'ldirilayotgan holat tozalanadi
      WorkStateStore.clearTemporaryWorkState(_currentUser!.id);
    }
    _isLocked = false;
    _unlockCount++;
    notifyListeners();
  }

  /// Ilovani zudlik bilan qulflash (foydalanuvchi qulflash tugmasini bosganda)
  void lockNow() {
    if (_currentUser != null) {
      WorkStateStore.recordActiveTime(_currentUser!.id);
      _isLocked = true;
      notifyListeners();
    }
  }

  /// Yangi PIN kod o'rnatish
  void setPin(String newPin) {
    if (_currentUser == null) return;
    LocalSecurityStore.savePin(userId: _currentUser!.id, pin: newPin, enabled: true);
    _isLocked = false;
    _unlockCount++;
    notifyListeners();
  }

  /// Qulfni yoqish yoki o'chirish
  void setLockEnabled(bool enabled) {
    if (_currentUser == null) return;
    LocalSecurityStore.setLockEnabled(userId: _currentUser!.id, enabled: enabled);
    if (!enabled) {
      _isLocked = false;
    }
    notifyListeners();
  }

  /// PIN kodni butunlay o'chirish
  void removePin() {
    if (_currentUser == null) return;
    LocalSecurityStore.removePin(_currentUser!.id);
    _isLocked = false;
    notifyListeners();
  }

  /// Logout bo'lganda barcha vaqtinchalik holatlarni tozalash
  void onLogout() {
    if (_currentUser != null) {
      WorkStateStore.clearAll(_currentUser!.id);
    }
    _currentUser = null;
    _isLocked = false;
    _unlockCount = 0;
    _lastUnlockWithin30Min = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _inactiveTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
