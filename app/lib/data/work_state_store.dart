import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'app_data_root.dart';
import '../core/brand.dart';
import '../core/local_crypto.dart';
import '../domain/models.dart';
import 'local_storage_service.dart';

/// Foydalanuvchining 30 daqiqalik vaqtinchalik ish holatini (ochilgan oyna, savat, formalar)
/// saqlash va tiklash xizmati.
class SavedWorkState {
  final int userId;
  final DateTime lastActiveTime;
  final int lastNavIndex;
  final List<CartLine> cartLines;
  final List<HeldCart> heldCarts;
  final Map<String, dynamic> posDraft;

  SavedWorkState({
    required this.userId,
    required this.lastActiveTime,
    required this.lastNavIndex,
    required this.cartLines,
    required this.heldCarts,
    this.posDraft = const {},
  });

  /// 30 daqiqa (1800 soniya) ichida qaytganligini tekshirish
  bool get isWithin30Minutes {
    final diff = DateTime.now().difference(lastActiveTime);
    return diff.inSeconds >= 0 && diff.inMinutes < 30;
  }

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'lastActiveTime': lastActiveTime.toIso8601String(),
        'lastNavIndex': lastNavIndex,
        'cartLines': cartLines.map((l) => l.toJson()).toList(),
        'heldCarts': heldCarts.map((h) => h.toJson()).toList(),
        'posDraft': posDraft,
      };

  factory SavedWorkState.fromJson(Map<String, dynamic> j) {
    return SavedWorkState(
      userId: (j['userId'] as num?)?.toInt() ?? 0,
      lastActiveTime: DateTime.tryParse(j['lastActiveTime']?.toString() ?? '') ?? DateTime.now(),
      lastNavIndex: (j['lastNavIndex'] as num?)?.toInt() ?? 0,
      cartLines: (j['cartLines'] as List<dynamic>?)
              ?.map((item) => CartLine.fromJson(item as Map<String, dynamic>))
              .toList() ??
          [],
      heldCarts: (j['heldCarts'] as List<dynamic>?)
              ?.map((item) => HeldCart.fromJson(item as Map<String, dynamic>))
              .toList() ??
          [],
      posDraft: (j['posDraft'] as Map<String, dynamic>?) ?? {},
    );
  }
}

class WorkStateStore {
  static const String _prefPrefix = Brand.workStatePrefix;

  static File? _getDesktopFile(int userId) {
    if (kIsWeb) return null;
    try {
      final appData = appDataRoot();
      final dir = Directory('$appData/${Brand.storageFolder}/work_state');
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      return File('${dir.path}/user_${userId}_state.json');
    } catch (_) {
      return null;
    }
  }

  /// Foydalanuvchining joriy ish holatini to'liq saqlash
  static void saveState({
    required int userId,
    required int navIndex,
    required List<CartLine> cartLines,
    required List<HeldCart> heldCarts,
    Map<String, dynamic>? posDraft,
    DateTime? activeTime,
  }) {
    try {
      final state = SavedWorkState(
        userId: userId,
        lastActiveTime: activeTime ?? DateTime.now(),
        lastNavIndex: navIndex,
        cartLines: cartLines.map((l) => l.copy()).toList(),
        heldCarts: heldCarts,
        posDraft: posDraft ?? {},
      );

      final jsonStr = jsonEncode(state.toJson());
      final sealed = LocalCrypto.sealText(jsonStr);
      LocalStorageService.setString('$_prefPrefix$userId', sealed);

      final f = _getDesktopFile(userId);
      if (f != null) {
        f.writeAsStringSync(sealed);
      }
    } catch (_) {}
  }

  /// Ilova fokusni yo'qotganda yoki minimallashtirilganda oxirgi faol vaqtni darhol yangilash
  static void recordActiveTime(int userId) {
    final existing = getSavedState(userId);
    if (existing != null) {
      saveState(
        userId: userId,
        navIndex: existing.lastNavIndex,
        cartLines: existing.cartLines,
        heldCarts: existing.heldCarts,
        posDraft: existing.posDraft,
        activeTime: DateTime.now(),
      );
    } else {
      saveState(
        userId: userId,
        navIndex: 0,
        cartLines: [],
        heldCarts: [],
        activeTime: DateTime.now(),
      );
    }
  }

  /// Saqlangan ish holatini o'qish
  static SavedWorkState? getSavedState(int userId) {
    try {
      String? raw = LocalStorageService.getString('$_prefPrefix$userId');
      if (raw == null || raw.trim().isEmpty) {
        final f = _getDesktopFile(userId);
        if (f != null && f.existsSync()) {
          raw = f.readAsStringSync();
          if (raw.trim().isNotEmpty) {
            LocalStorageService.setString('$_prefPrefix$userId', raw);
          }
        }
      }
      if (raw == null || raw.trim().isEmpty) return null;
      final text = LocalCrypto.unsealText(raw);
      if (text == null || text.trim().isEmpty) return null;
      final map = jsonDecode(text) as Map<String, dynamic>;
      final parsed = SavedWorkState.fromJson(map);
      if (!LocalCrypto.isSealed(raw)) {
        final resealed = LocalCrypto.sealText(text);
        LocalStorageService.setString('$_prefPrefix$userId', resealed);
        _getDesktopFile(userId)?.writeAsStringSync(resealed);
      }
      return parsed;
    } catch (_) {
      return null;
    }
  }

  /// 30 daqiqa ichida qaytganmi?
  static bool isWithin30Minutes(int userId) {
    final state = getSavedState(userId);
    if (state == null) return false;
    return state.isWithin30Minutes;
  }

  /// 30 daqiqadan oshganda vaqtinchalik to'ldirilayotgan holatni tozalash
  static void clearTemporaryWorkState(int userId) {
    try {
      final existing = getSavedState(userId);
      if (existing != null) {
        // Faqat navIndexni 0 (Asosiy oyna) ga o'tkazib, savatni bo'shatamiz
        saveState(
          userId: userId,
          navIndex: 0,
          cartLines: [],
          heldCarts: [],
          posDraft: {},
          activeTime: existing.lastActiveTime,
        );
      }
    } catch (_) {}
  }

  /// Foydalanuvchi Logout qilganda butunlay tozalash
  static void clearAll(int userId) {
    try {
      LocalStorageService.remove('$_prefPrefix$userId');
      final f = _getDesktopFile(userId);
      if (f != null && f.existsSync()) {
        f.deleteSync();
      }
    } catch (_) {}
  }
}
