import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/state/currency_controller.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/ui/products_screen.dart';
import 'package:stonex_erp/ui/stock_screen.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/ui/qty_unit_menu.dart';

Product _p(Map<String, dynamic> extra) => Product.fromJson({
      'id': 1, 'name': 'Test', 'price': 100, 'cost_price': 50, 'stock': 10, 'unit': 'm2', ...extra,
    });

void main() {
  test('Xomashyo (dona): faqat donada, pachka/m² yo‘q', () {
    final u = qtyUnitsFor(_p({'category': 'Xomashyo', 'unit': 'dona', 'box_m2': 1.44}));
    expect(u.map((e) => e.label), ['dona']);
  });

  test('Kafel / kerama granit: m², dona va pachka; to‘g‘ri aylantiradi', () {
    final kafel = _p({'category': 'Kafel', 'tile_length': 60, 'tile_width': 60, 'box_pieces': 4});
    final u = qtyUnitsFor(kafel);
    expect(u.map((e) => e.code), ['base', 'dona', 'pachka']);
    expect(u.first.label, 'm²');
    expect(toBaseQty(10, u[1]), 3.6); // 10 dona x 0.36 m²
    expect(toBaseQty(-2, u[2]), -2.88); // -2 pachka x 1.44 m²
    final kg = qtyUnitsFor(_p({'category': 'Kerama granit', 'box_m2': 1.6}));
    expect(kg.map((e) => e.code), ['base', 'pachka']); // o'lchami yo'q — dona chiqmaydi
    // Pachka hajmi kiritilmagan kafel: taxminiy pachka taklif qilinmaydi
    expect(qtyUnitsFor(_p({'category': 'Kafel', 'tile_length': 30, 'tile_width': 60})).map((e) => e.code),
        ['base', 'dona']);
  });

  Future<void> openEditor(WidgetTester tester, Product p) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final repo = MockProductRepository(MockStore());
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => CurrencyController(),
      child: MaterialApp(home: Scaffold(body: ProductDialog(repo: repo, product: p))),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('Mahsulot formasi: xomashyo (dona) da pachka va m² maydoni chiqmaydi', (tester) async {
    await openEditor(tester, _p({'category': 'Xomashyo', 'unit': 'dona', 'box_m2': 1.44, 'box_pieces': 10}));
    expect(find.text('Pachkada (dona)'), findsNothing);
    expect(find.textContaining('1 pachka ='), findsNothing);
  });

  testWidgets('Mahsulot formasi: kafelda pachka va m² maydoni bor', (tester) async {
    await openEditor(tester, _p({'category': 'Kafel', 'box_m2': 1.44}));
    expect(find.text('Pachkada (dona)'), findsWidgets);
  });

  testWidgets('Ombor → Tuzatish: ☰ menyudan pachka tanlanadi, m² ga aylantirib yoziladi', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = MockStore();
    final repos = AppRepositories(
      auth: MockAuthRepository(store), products: MockProductRepository(store),
      sales: MockSalesRepository(store), finance: MockFinanceRepository(store),
      production: MockProductionRepository(store), users: MockUserRepository(store),
      stock: MockStockRepository(store), notifications: MockNotificationRepository(store),
      customers: MockCustomerRepository(store), attendance: MockAttendanceRepository(store),
      deliveries: MockDeliveryRepository(store),
    );
    final tile = await repos.products.create(
        _p({'name': 'Zz Kafel 60x60', 'category': 'Kafel', 'tile_length': 60, 'tile_width': 60,
            'box_pieces': 4}),
        initialStock: 100);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AppRepositories>.value(value: repos),
        ChangeNotifierProvider(create: (_) => CurrencyController()),
      ],
      child: const MaterialApp(home: Scaffold(body: StockScreen())),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Zz Kafel 60x60').first, 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    final nameY = tester.getCenter(find.text('Zz Kafel 60x60').first).dy;
    final buttons = find.widgetWithText(OutlinedButton, 'Tuzatish').evaluate().toList();
    buttons.sort((a, b) => (tester.getCenter(find.byWidget(a.widget)).dy - nameY).abs()
        .compareTo((tester.getCenter(find.byWidget(b.widget)).dy - nameY).abs()));
    await tester.tap(find.byWidget(buttons.first.widget));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('qty_unit_menu')));
    await tester.pumpAndSettle();
    expect(find.textContaining('dona  (1 = 0.36'), findsOneWidget);
    await tester.tap(find.textContaining('pachka  (1 = 1.44'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('adjust_qty')), '-2');
    await tester.pumpAndSettle();
    expect(find.text('= -2.88 m²'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Tuzatish sababi (majburiy)'), 'qayta sanash');
    await tester.tap(find.widgetWithText(FilledButton, 'Tuzatish'));
    await tester.pumpAndSettle();
    final after = (await repos.products.list()).firstWhere((x) => x.id == tile.id);
    expect(after.stock, closeTo(97.12, 0.0001)); // 100 - 2 pachka (2.88 m²)
    await tester.pump(const Duration(seconds: 1)); // oyna maydonlari tozalanishini kutish
  });
}
