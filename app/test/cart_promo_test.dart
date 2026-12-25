import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/core/brand.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/state/auth_controller.dart';
import 'package:stonex_erp/state/cart_controller.dart';
import 'package:stonex_erp/state/currency_controller.dart';
import 'package:stonex_erp/ui/pos_screen.dart';

class _FakeSales implements SalesRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Tannarx yashirilgan rol (kassir): server narxni tannarxdan past deb aytadi.
class _HiddenCostProducts extends MockProductRepository {
  _HiddenCostProducts(super.store);
  final asked = <double>[];
  @override
  Future<bool?> checkPriceBelowCost(int productId, double price) async {
    asked.add(price);
    return price < 90000;
  }
}

void main() {
  test('Pachka birligida qalamcha chegirmasi va tannarxdan past holat', () async {
    const pachkaTile = Product(
      id: 3,
      sku: 'PACH-1',
      name: 'Kafel Pachka',
      category: 'Kafel',
      unit: 'm2',
      boxPieces: 4,
      boxM2: 1.44,
      price: 120000,
      costPrice: 90000,
      stock: 50,
    );
    final cart = CartController(_FakeSales());
    cart.add(pachkaTile, quantity: 2);
    final line = cart.lines.first;
    cart.update(line, inPachka: true, quantity: 2); // 2 pachka = 2.88 m2
    expect(line.baseQty, 2.88);

    // 10 000 so'm pasaytirilsa -> 10 000 * 2.88 = 28 800 so'm chegirma
    cart.setManualPrice(line, 110000);
    expect(line.priceDiscount, closeTo(28800, 0.01));
    expect(cart.priceDiscount, closeTo(28800, 0.01));
    expect(cart.hasBelowCost, isFalse);

    cart.setManualPrice(line, 90000); // tannarxning o'zida ruxsat
    expect(line.isBelowCost, isFalse);

    cart.setManualPrice(line, 85000); // tannarxdan past: sotuv bloklanadi
    expect(cart.hasBelowCost, isTrue);
    await expectLater(() => cart.checkout(paid: cart.total), throwsStateError);
    expect(cart.lines, hasLength(1));
  });

  test('Eski Namuna Kafel savatidagi qalamcha narxi ochiladi', () {
    const tile = Product(
        id: 1, sku: 'K', name: 'Kafel', unit: 'm2', price: 80000, costPrice: 50000, stock: 9);
    final json = CartLine(tile, quantity: 2).toJson()
      ..['manualPrice'] = true
      ..['unitPriceOverride'] = 70000;
    final l = CartLine.fromJson(json);
    expect(l.manualPrice, 70000);
    expect(l.priceDiscount, 20000);
  });

  testWidgets('Tannarx yashirilgan kassirda narxni server tekshiradi', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = MockStore();
    final products = _HiddenCostProducts(store);
    final repos = AppRepositories(
      auth: MockAuthRepository(store),
      products: products,
      sales: MockSalesRepository(store),
      finance: MockFinanceRepository(store),
      production: MockProductionRepository(store),
      users: MockUserRepository(store),
      stock: MockStockRepository(store),
      notifications: MockNotificationRepository(store),
      customers: MockCustomerRepository(store),
      attendance: MockAttendanceRepository(store),
      deliveries: MockDeliveryRepository(store),
    );
    final cart = CartController(repos.sales);
    // Kassirga tannarx 0 bo'lib keladi
    cart.add(const Product(
        id: 77, sku: 'H-1', name: 'Kafel', category: 'Kafel', unit: 'm2',
        price: 100000, costPrice: 0, stock: 50));
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AppRepositories>.value(value: repos),
        ChangeNotifierProvider(create: (_) => AuthController(repos.auth)),
        ChangeNotifierProvider<CartController>.value(value: cart),
        ChangeNotifierProvider(create: (_) => CurrencyController()),
      ],
      child: const MaterialApp(home: Scaffold(body: PosScreen())),
    ));
    await tester.pump(const Duration(milliseconds: 500));
    final price = find.widgetWithText(TextField, 'Sotish narxi (1 m² uchun)');

    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pumpAndSettle();
    await tester.enterText(price, '85000');
    await tester.tap(find.text('Saqlash'));
    await tester.pumpAndSettle();
    expect(products.asked, [85000]);
    expect(find.text('Tannarxdan past narxda sotib bo‘lmaydi'), findsOneWidget);
    expect(cart.lines.first.manualPrice, isNull);

    await tester.enterText(price, '95000');
    await tester.tap(find.text('Saqlash'));
    await tester.pumpAndSettle();
    expect(cart.lines.first.manualPrice, 95000);
  });

  testWidgets('Dollar faqat dollar ishlatadigan brendda ko‘rinadi (kassa)', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = MockStore();
    final repos = AppRepositories(
      auth: MockAuthRepository(store),
      products: MockProductRepository(store),
      sales: MockSalesRepository(store),
      finance: MockFinanceRepository(store),
      production: MockProductionRepository(store),
      users: MockUserRepository(store),
      stock: MockStockRepository(store),
      notifications: MockNotificationRepository(store),
      customers: MockCustomerRepository(store),
      attendance: MockAttendanceRepository(store),
      deliveries: MockDeliveryRepository(store),
    );
    final cart = CartController(repos.sales);
    cart.add(const Product(
        id: 5, sku: 'U-1', name: 'Kafel', category: 'Kafel', unit: 'm2',
        price: 100000, costPrice: 50000, stock: 50));
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AppRepositories>.value(value: repos),
        ChangeNotifierProvider(create: (_) => AuthController(repos.auth)),
        ChangeNotifierProvider<CartController>.value(value: cart),
        ChangeNotifierProvider(create: (_) => CurrencyController()),
      ],
      child: const MaterialApp(home: Scaffold(body: PosScreen())),
    ));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('To‘lovni qabul qilish'));
    await tester.pumpAndSettle();
    final usdField = find.widgetWithText(TextField, 'To‘lov (\$ USD)');
    expect(usdField, Brand.usesUsd ? findsOneWidget : findsNothing);
    expect(find.textContaining('dollarda'), Brand.usesUsd ? findsWidgets : findsNothing);
  });
}
