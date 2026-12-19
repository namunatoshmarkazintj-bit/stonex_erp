import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../domain/models.dart';
import 'config.dart';
import 'format.dart';

/// Nasiyani eslatish uchun telefonning SMS ilovasini tayyor matn bilan ochish.
///
/// SMS'ni foydalanuvchining o'zi yuboradi, shuning uchun SEND_SMS ruxsati kerak emas.
class SmsReminder {
  /// Testlarda almashtiriladi.
  @visibleForTesting
  static Future<bool> Function(Uri uri) launcher =
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

  /// SMS ilovasi bor qurilma: Android / iPhone (telefon brauzeri ham).
  static bool get isSupported =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  /// "90 123-45-67", "998901234567" → "+998901234567". Raqam yaroqsiz bo'lsa null.
  static String? normalizePhone(String? raw) {
    // Bir nechta raqam yozilgan bo'lsa, birinchisi olinadi
    final first = (raw ?? '').split(RegExp(r'[,;/\n]')).first.trim();
    final digits = first.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 9) return '+998$digits';
    if (digits.length < 10 || digits.length > 15) return null;
    return '+$digits';
  }

  static Uri uri(String phone, String text) =>
      Uri.parse('sms:$phone?body=${Uri.encodeComponent(text)}');

  /// "‘", "—" kabi belgilar SMS'ni 70 belgilik qismlarga bo'lib yuboradi (oddiysi 160),
  /// shuning uchun oddiy belgilarga almashtiriladi.
  static String plain(String text) => text
      .replaceAll(RegExp('[‘’ʻʼ`]'), "'")
      .replaceAll(RegExp('[“”«»]'), '"')
      .replaceAll(RegExp('[—–]'), '-')
      .replaceAll('\u00A0', ' ');

  static String _compose(String name, String debt) {
    final n = name.trim().isEmpty ? 'hurmatli mijoz' : name.trim();
    final phone = CompanyInfo.primaryPhone;
    return plain('Assalomu alaykum, $n! ${CompanyInfo.name}: $debt'
        " Iltimos, to'lovni amalga oshiring."
        '${phone.isEmpty ? '' : ' Tel: $phone'}');
  }

  /// Bitta chek bo'yicha eslatma.
  static String saleText(SaleResult s) {
    final due = s.debtDueDate;
    return _compose(
        s.customerName ?? '',
        "#${s.id}-chek bo'yicha ${money(s.debt)} qarzingiz bor."
        '${due == null ? '' : " To'lov muddati: ${formatDate(due)}."}');
  }

  /// Mijozning barcha cheklari bo'yicha umumiy eslatma.
  static String totalText(String name, double debt, int count) =>
      _compose(name, "$count ta chek bo'yicha jami ${money(debt)} qarzingiz bor.");

  /// SMS ilovasini ochadi; ochib bo'lmasa false.
  static Future<bool> open(String phone, String text) async {
    try {
      return await launcher(uri(phone, text));
    } catch (_) {
      return false;
    }
  }
}
