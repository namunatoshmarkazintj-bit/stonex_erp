import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stonex_erp/core/brand.dart';

/// Reklama Studio shriftlari ilovaga qo'shilgan va qalinlik (wght) ishlaydi.
void main() {
  // Studiya shriftlari faqat AI Reklama Studio bor brendda (NTJ) ilovaga qo'shiladi
  if (!Brand.studioEnabled) {
    test('Studiyasiz brendda studiya shriftlari kerak emas',
        () => expect(Brand.studioEnabled, isFalse));
    return;
  }
  setUpAll(() async {
    for (final (family, file) in [
      ('Manrope', 'assets/fonts/Manrope.ttf'),
      ('DM Sans', 'assets/fonts/DMSans.ttf'),
    ]) {
      final bytes = File(file).readAsBytesSync();
      await (FontLoader(family)
            ..addFont(Future.value(ByteData.view(bytes.buffer))))
          .load();
    }
  });

  double width(String family, FontWeight w) {
    final p = TextPainter(
      text: TextSpan(
          text: 'AI REKLAMA STUDIO 305',
          style: TextStyle(fontFamily: family, fontSize: 40, fontWeight: w)),
      textDirection: TextDirection.ltr,
    )..layout();
    return p.width;
  }

  test('pubspec shriftlarni e’lon qiladi', () {
    final spec = File('pubspec.yaml').readAsStringSync();
    expect(spec, contains('family: Manrope'));
    expect(spec, contains('family: DM Sans'));
  });

  for (final family in ['Manrope', 'DM Sans']) {
    test('$family: qalin matn oddiydan kengroq (o‘zgaruvchan shrift ishlaydi)',
        () {
      final thin = width(family, FontWeight.w300);
      final bold = width(family, FontWeight.w800);
      // ignore: avoid_print
      print('$family w300=$thin w800=$bold');
      expect(bold, greaterThan(thin * 1.03));
    });
  }
}
