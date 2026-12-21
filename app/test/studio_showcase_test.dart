import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stonex_erp/domain/studio_models.dart';
import 'package:stonex_erp/ui/studio/studio_showcase.dart';
import 'package:stonex_erp/ui/studio/studio_theme.dart';

StudioCatalogItem item(int id, String name, String category,
        {String? dims, String? back}) =>
    StudioCatalogItem(
      productId: id,
      name: name,
      category: category,
      dimensions: dims,
      price: 100,
      unit: 'm2',
      stock: 10,
      backImageUrl: back,
    );

Future<void> pumpShowcase(WidgetTester tester, Size size,
    List<StudioCatalogItem> items) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: StudioTheme(
      child: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: StudioShowcase(load: () async => items, onOpenCatalog: () {}),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  final items = [
    item(1, 'Krea 044', 'Kafel', dims: '30x60 sm'),
    item(2, 'Angola black', 'Kerama granit', dims: '60x120 sm • qalinlik 1 sm'),
    item(3, 'Granit blok', 'Granit'),
  ];

  test('O‘lchamlar matnidan bo‘yi, eni va qalinligi olinadi', () {
    final s = parseStudioSize('60x120 sm • qalinlik 1.2 sm', 'Kerama granit');
    expect((s.length, s.width, s.thickness), (60.0, 120.0, 1.2));
    final d = parseStudioSize(null, 'Kafel');
    expect((d.length, d.width, d.thickness), (60.0, 60.0, 0.8));
  });

  test('Qatlamlar: kafel devorga, kerama granit polga, boshqalarda yo‘q', () {
    final k = UsageLayers.forCategory('Kafel')!;
    expect(k.wall, isTrue);
    expect(k.layers.map((l) => l.name).toList(), [
      'Devor (g‘isht / beton)',
      'Maxsus gidroizolyatsiya',
      'Kafel kleyi',
      'Kafel',
    ]);
    final g = UsageLayers.forCategory('Kerama granit')!;
    expect(g.wall, isFalse);
    expect(g.layers.first.name, 'Beton asos (styajka)');
    expect(g.layers[2].name, 'Plitka kleyi');
    expect(UsageLayers.forCategory('Granit'), isNull);
  });

  for (final size in const [Size(1400, 1300), Size(400, 1800)]) {
    testWidgets('Lenta, ‹ › tugmalari va qatlamlar ishlaydi (${size.width.toInt()} px)',
        (tester) async {
      await pumpShowcase(tester, size, items);
      // Tartib: alifbo bo'yicha (hammasi rasmsiz) — Angola, Granit, Krea
      expect(find.text('Kerama granit polga qanday yotqiziladi'), findsOneWidget);
      expect(find.text('Plitka kleyi'), findsOneWidget);
      expect(find.text('Old tomoni'.toUpperCase()), findsOneWidget);
      expect(find.text('Orqa tomoni rasmi yuklanmagan'), findsOneWidget);

      await tester.tap(find.byTooltip('Keyingi mahsulot'));
      await tester.pumpAndSettle();
      expect(find.textContaining('qanday'), findsNothing); // granitda qatlam yo'q

      await tester.tap(find.byTooltip('Keyingi mahsulot'));
      await tester.pumpAndSettle();
      expect(find.text('Kafel devorga qanday yopishtiriladi'), findsOneWidget);
      expect(find.text('Maxsus gidroizolyatsiya'), findsOneWidget);

      // Oxiridan boshiga aylanadi, orqaga tugmasi ham ishlaydi
      await tester.tap(find.byTooltip('Keyingi mahsulot'));
      await tester.pumpAndSettle();
      expect(find.text('Kerama granit polga qanday yotqiziladi'), findsOneWidget);
      await tester.tap(find.byTooltip('Oldingi mahsulot'));
      await tester.pumpAndSettle();
      expect(find.text('Kafel devorga qanday yopishtiriladi'), findsOneWidget);

      // 3D: aylantirish va «Orqa» tugmasi xatosiz ishlaydi
      await tester.drag(find.byType(Product3DViewer), const Offset(120, 30));
      await tester.tap(find.text('Orqa'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Qatlamlarni yig‘ish'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Qatlamlarni yig‘ish'));
      await tester.pumpAndSettle();
      expect(find.text('Qatlamlarni ajratish'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
