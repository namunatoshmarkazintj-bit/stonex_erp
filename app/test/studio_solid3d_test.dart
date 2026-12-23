import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stonex_erp/domain/studio_models.dart';
import 'package:stonex_erp/ui/studio/studio_showcase.dart';
import 'package:stonex_erp/ui/studio/studio_theme.dart';

/// Shaffof fonli, tepasida «tilchasi» bor oq qadoq — sintetik namuna.
Uint8List _cutout() {
  final im = img.Image(width: 200, height: 220, numChannels: 4);
  img.fillRect(im,
      x1: 10,
      y1: 30,
      x2: 190,
      y2: 210,
      color: img.ColorRgba8(235, 235, 232, 255));
  img.fillRect(im,
      x1: 60,
      y1: 10,
      x2: 140,
      y2: 30,
      color: img.ColorRgba8(235, 235, 232, 255));
  img.fillCircle(im,
      x: 100, y: 120, radius: 55, color: img.ColorRgba8(20, 20, 20, 255));
  return Uint8List.fromList(img.encodePng(im));
}

void main() {
  testWidgets('Rasmli mahsulot quti emas, yaxlit jism: oralarida qatlamlar bor',
      (tester) async {
    final bytes = Platform.environment['SOLID_IMG'] != null
        ? File(Platform.environment['SOLID_IMG']!).readAsBytesSync()
        : _cutout();
    debugStudioImages['/uploads/products/disk.png'] = bytes;
    addTearDown(debugStudioImages.clear);
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      home: StudioTheme(
        child: Scaffold(
          backgroundColor: const Color(0xFF2A2418),
          body: RepaintBoundary(
            key: key,
            child: ColoredBox(
              color: const Color(0xFF2A2418),
              child: Product3DViewer(
                large: true,
                product: const StudioCatalogItem(
                  productId: 1,
                  name: 'Disk',
                  category: 'Xomashyo',
                  price: 0,
                  unit: 'dona',
                  stock: 1,
                  frontImageUrl: '/uploads/products/disk.png',
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.runAsync(() async {
      await precacheImage(
          MemoryImage(bytes), tester.element(find.byType(Product3DViewer)));
    });
    await tester.pumpAndSettle();
    // Qatlamlar (mahsulot shaklida, qirra rangida) + old rasm; qutining yon yuzlari yo'q
    expect(find.byType(ColorFiltered), findsWidgets);
    final shot = Platform.environment['SOLID_SHOT'];
    if (shot != null) {
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final im = await boundary.toImage();
        final png = await im.toByteData(format: ui.ImageByteFormat.png);
        File(shot).writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  });
}
