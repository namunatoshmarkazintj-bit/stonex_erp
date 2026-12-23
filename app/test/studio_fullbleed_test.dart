import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stonex_erp/domain/studio_models.dart';
import 'package:stonex_erp/ui/studio/studio_showcase.dart';
import 'package:stonex_erp/ui/studio/studio_theme.dart';

StudioCatalogItem item(int id, String name, String category, {String? dims}) =>
    StudioCatalogItem(
      productId: id,
      name: name,
      category: category,
      dimensions: dims,
      price: 100,
      unit: 'm2',
      stock: 10,
    );

void main() {
  final items = [
    item(1, 'Krea 044', 'Kafel', dims: '30x60 sm'),
    item(2, 'Angola black', 'Kerama granit', dims: '60x120 sm'),
    item(3, 'Granit blok', 'Granit'),
  ];

  testWidgets('To‘liq ekran vitrina: rasm/3D, lenta, to‘liq ekran va chiqish',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    int? full;
    var closed = false;
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      home: StudioTheme(
        child: Scaffold(
          body: RepaintBoundary(
            key: key,
            child: StudioShowcase(
              load: () async => items,
              fullBleed: true,
              initialProductId: 3,
              onFullscreen: (id) => full = id,
              onClose: () => closed = true,
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // Tanlangan mahsulotdan boshlanadi (alifbo: Angola, Granit, Krea → Granit 2-o'rinda)
    expect(find.text('2 / 3'), findsOneWidget);
    expect(find.text('Rasm'), findsOneWidget);
    expect(find.textContaining('Rasm yuklanmagan'),
        findsOneWidget); // rasm rejimi, rasm yo'q
    expect(
        find.text('Old tomoni'.toUpperCase()), findsNothing); // yon panel yo'q
    expect(find.text('Krea 044'), findsWidgets); // lenta bor

    if (Platform.environment['STUDIO_SHOT'] != null) {
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final img = await boundary.toImage();
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File(Platform.environment['STUDIO_SHOT']!)
            .writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rasm yuklanmagan'), findsNothing);
    expect(find.text('Orqa'), findsOneWidget); // 3D ko'rinish tugmalari

    // O'q tugmalari yo'q: klaviatura ← → bilan almashtiriladi
    expect(find.byTooltip('Keyingi mahsulot'), findsNothing);
    expect(find.byTooltip('Keyingi'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('To‘liq ekran'));
    expect(full, 1); // Krea 044
    await tester.tap(find.byTooltip('Chiqish (Esc)'));
    expect(closed, isTrue);
  });
}
