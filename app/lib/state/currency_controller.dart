import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config.dart';

class CurrencyController extends ChangeNotifier {
  CurrencyController() {
    _loadSavedCustomRate();
    // Controller yaratilishi bilan internetdan yangi kursni oladi
    fetchLiveRate();
  }

  static const _prefKey = 'custom_usd_rate';

  double _usdRate = 12023.0; // Standart boshlang'ich kurs
  double _cbuRate = 12023.0; // Markaziy bank kursi
  String _cbuDiff = '0.00';
  String _cbuDate = '';
  DateTime? _lastUpdated;
  bool _isLoading = false;
  bool _isCustom = false;
  String? _errorMessage;

  double get usdRate => _usdRate;
  double get cbuRate => _cbuRate;
  String get cbuDiff => _cbuDiff;
  String get cbuDate => _cbuDate;
  DateTime? get lastUpdated => _lastUpdated;
  bool get isLoading => _isLoading;
  bool get isCustom => _isCustom;
  String? get errorMessage => _errorMessage;

  /// Qo'lda kiritilgan kurs dastur qayta ochilganda ham saqlanib qoladi
  Future<void> _loadSavedCustomRate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getDouble(_prefKey);
      if (saved != null && saved > 0) {
        _usdRate = saved;
        _isCustom = true;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _saveCustomRate(double? rate) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (rate == null) {
        await prefs.remove(_prefKey);
      } else {
        await prefs.setDouble(_prefKey, rate);
      }
    } catch (_) {}
  }

  /// So'mdan AQSH dollariga hisoblash
  double toUsd(double uzs) {
    if (_usdRate <= 0) return 0.0;
    return uzs / _usdRate;
  }

  /// AQSH dollaridan so'mga hisoblash
  double toUzs(double usd) {
    return usd * _usdRate;
  }

  /// Do'kon o'zining kursini belgilashi (masalan $1 = 12 100 so'm); barcha hisob-kitoblar shu kurs bilan
  void setCustomRate(double customRate) {
    if (customRate <= 0) return;
    _usdRate = customRate;
    _isCustom = true;
    _lastUpdated = DateTime.now();
    _saveCustomRate(customRate);
    notifyListeners();
  }

  /// Do'kon kursini yana Markaziy Bank kursiga tenglashtirish
  void resetToCbuRate() {
    _usdRate = _cbuRate;
    _isCustom = false;
    _saveCustomRate(null);
    notifyListeners();
  }

  /// "Qaytarish": manbadan (Markaziy bank) hozirgi real kursni olib, unga qaytish
  Future<void> resetToLiveRate() async {
    _isCustom = false;
    _saveCustomRate(null);
    await fetchLiveRate();
    _usdRate = _cbuRate;
    notifyListeners();
  }

  /// Markaziy Bankdan yoki server keshidan oxirgi kursni yangilash
  Future<void> fetchLiveRate() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    bool success = false;

    // 1. Birinchi navbatda backend server orqali tekshirish
    try {
      final backendUrl = Uri.parse('${AppConfig.apiBaseUrl}/finance/currency-rate');
      final resp = await http.get(backendUrl).timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final rateVal = (data['rate'] as num?)?.toDouble();
        if (rateVal != null && rateVal > 0) {
          _cbuRate = rateVal;
          _cbuDiff = (data['diff'] ?? '').toString();
          _cbuDate = (data['date'] ?? '').toString();
          if (!_isCustom) {
            _usdRate = rateVal;
          }
          _lastUpdated = DateTime.now();
          success = true;
        }
      }
    } catch (_) {
      // Backend mavjud bo'lmasa yoki timeout bo'lsa, to'g'ridan-to'g'ri CBU ochiq API sidan olamiz
    }

    // 2. Agar backend orqali olinmagan bo'lsa, CBU ochiq API sidan to'g'ridan-to'g'ri olish
    if (!success) {
      try {
        final cbuUrl = Uri.parse('https://cbu.uz/uz/arkhiv-kursov-valyut/json/');
        final resp = await http.get(cbuUrl).timeout(const Duration(seconds: 5));
        if (resp.statusCode == 200) {
          final list = jsonDecode(resp.body) as List<dynamic>;
          for (final item in list) {
            if (item is Map<String, dynamic> && item['Ccy'] == 'USD') {
              final rateVal = double.tryParse((item['Rate'] ?? '').toString()) ?? 12023.0;
              _cbuRate = rateVal;
              _cbuDiff = (item['Diff'] ?? '0.00').toString();
              _cbuDate = (item['Date'] ?? '').toString();
              if (!_isCustom) {
                _usdRate = rateVal;
              }
              _lastUpdated = DateTime.now();
              success = true;
              break;
            }
          }
        }
      } catch (e) {
        _errorMessage = 'Internetdan kursni yangilab bo‘lmadi';
      }
    }

    _isLoading = false;
    notifyListeners();
  }
}
