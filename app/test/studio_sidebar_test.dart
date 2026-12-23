import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/state/auth_controller.dart';
import 'package:stonex_erp/ui/studio/studio_shell.dart';

Future<void> _shot(WidgetTester tester, GlobalKey key, String suffix) async {
  final path = Platform.environment['STUDIO_SHOT_DIR'];
  if (path == null) return;
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final img = await boundary.toImage();
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$path/studio_sidebar_$suffix.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

void main() {
  testWidgets('Studio: bo‘limlar chapda, ochiladi-yopiladi (yopiqda faqat ikonkalar)',
      (tester) async {
    tester.view.physicalSize = const Size(1500, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MockStore();
    final key = GlobalKey();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthController(MockAuthRepository(store))),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: RepaintBoundary(key: key, child: const AiReklamaStudioScreen()),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));

    // Ochiq: nomlar ko'rinadi
    for (final t in ['Bosh sahifa', 'Mahsulotlar katalogi', 'Tayyor mahsulotlar', 'AI Interyer Designer']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(find.byIcon(Icons.collections_bookmark_rounded), findsOneWidget);
    await _shot(tester, key, 'open');

    // Yopiladi: nomlar yo'q, ikonkalar qoladi (nomi — tooltip)
    await tester.tap(find.byTooltip('Menyuni yopish'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('Mahsulotlar katalogi'), findsNothing);
    expect(find.byIcon(Icons.collections_bookmark_rounded), findsOneWidget);
    expect(find.byTooltip('Mahsulotlar katalogi'), findsOneWidget);
    await _shot(tester, key, 'closed');

    // Qayta ochiladi
    await tester.tap(find.byTooltip('Menyuni ochish'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('Mahsulotlar katalogi'), findsOneWidget);
  });
}
