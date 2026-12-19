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
      .replaceAll('№', '#')
      .replaceAll('²', '2')
      .replaceAll('\u00A0', ' ');

  /// Bitta eslatmada ko'rsatiladigan mahsulotlar soni: ko'pi SMS'ni juda uzaytiradi.
  static const maxItems = 8;

  /// Chek qatorlari: "- YONGXIN 2-sort (68 pachka) - 97.92 m²".
  /// [units] — mahsulot id'si bo'yicha o'lchov birligi.
  static List<String> itemLines(SaleResult s, [Map<int, String> units = const {}]) {
    final returned = s.status == 'partially_returned';
    return [
      for (final it in s.items)
        if (it.quantity > 0) _itemLine(it, units[it.productId], returned),
    ];
  }

  static String _itemLine(SaleItemRecord it, String? unit, bool returned) {
    var name = it.productName
        // Sortdan boshqa kvadrat qavslar (kesish o'lchami, izoh) SMS'ga sig'maydi
        .replaceAllMapped(RegExp(r'\[([^\]]*)\]'), (m) {
      final inside = m.group(1)!;
      return inside.toLowerCase().contains('sort') ? inside : '';
    });
    if (returned) {
      // Tovar qisman qaytgan: nomdagi dastlabki miqdor endi noto'g'ri
      name = name.replaceAll(RegExp(r'\(\s*[\d.,]+\s*(pachka|dona)\s*\)'), '');
    }
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    final u = unit == null ? '' : ' ${unit == 'm2' ? 'm²' : unit}';
    return '- $name - ${qty(it.quantity)}$u';
  }

  /// Olingan mahsulotlar ro'yxati (hammasi bo'lib [maxItems] tagacha).
  /// Bir nechta chek bo'lsa, har biri o'z raqami va sanasi ostida chiqadi.
  static String _products(List<SaleResult> sales, Map<int, String> units) {
    final out = <String>[];
    var left = maxItems;
    var hidden = 0;
    for (final s in sales) {
      final lines = itemLines(s, units);
      final shown = lines.take(left).toList();
      left -= shown.length;
      hidden += lines.length - shown.length;
      if (sales.length > 1) {
        out.add('№${s.id}${_dateOf(s, ' (', ')')}${shown.isEmpty ? '' : ':'}');
      }
      out.addAll(shown);
    }
    if (hidden > 0) out.add('va yana $hidden ta mahsulot');
    return out.isEmpty ? '' : 'Olingan mahsulotlar:\n${out.join('\n')}';
  }

  static String _dateOf(SaleResult s, String before, String after) =>
      s.createdAt == null ? '' : '$before${formatDate(s.createdAt!)}$after';

  static String _letter(String name, List<String> body) {
    final n = name.trim();
    final phone = CompanyInfo.primaryPhone;
    return [
      'Assalomu alaykum, hurmatli ${n.isEmpty ? 'mijoz' : n}!',
      'Sizga ${CompanyInfo.name} tomonidan eslatma.',
      ...body.where((p) => p.isNotEmpty),
      'Hamkorligingiz uchun rahmat!\n${CompanyInfo.name}'
          '${phone.isEmpty ? '' : '\nTel: $phone'}',
    ].join('\n\n');
  }

  /// Bitta chek bo'yicha eslatma xati.
  static String saleLetter(SaleResult s, [Map<int, String> units = const {}]) {
    final due = s.debtDueDate;
    final now = DateTime.now();
    final overdue =
        due != null && due.isBefore(DateTime(now.year, now.month, now.day));
    return _letter(s.customerName ?? '', [
      '${_dateOf(s, '', ' sanasidagi ')}№${s.id}-sonli xaridingiz bo‘yicha '
          '${money(s.debt)} to‘lov qoldig‘i mavjud.',
      _products([s], units),
      if (due != null)
        overdue
            ? 'To‘lov muddati ${formatDate(due)} kuni tugagan.'
            : 'To‘lov muddati: ${formatDate(due)}.',
      due != null && !overdue
          ? 'Imkoningiz bo‘lganda, to‘lovni belgilangan muddatda amalga oshirishingizni so‘raymiz.'
          : 'Imkon qadar tezroq to‘lovni amalga oshirishingizni so‘raymiz.',
    ]);
  }

  /// Mijozning barcha nasiya cheklari bo'yicha umumiy eslatma xati.
  static String totalLetter(String name, List<SaleResult> sales,
          [Map<int, String> units = const {}]) =>
      _letter(name, [
        '${sales.length} ta xaridingiz bo‘yicha jami '
            '${money(sales.fold<double>(0, (a, s) => a + s.debt))} to‘lov qoldig‘i mavjud.',
        _products(sales, units),
        'Imkon qadar tezroq to‘lovni amalga oshirishingizni so‘raymiz.',
      ]);

  /// SMS ilovasini ochadi; ochib bo'lmasa false.
  static Future<bool> open(String phone, String text) async {
    try {
      return await launcher(uri(phone, text));
    } catch (_) {
      return false;
    }
  }
}
