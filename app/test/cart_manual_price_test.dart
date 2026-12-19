import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/core/theme.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/state/auth_controller.dart';
import 'package:stonex_erp/state/cart_controller.dart';
import 'package:stonex_erp/state/currency_controller.dart';
import 'package:stonex_erp/ui/home_shell.dart';
import 'package:stonex_erp/ui/pos_screen.dart';

const _tile = Product(
  id: 1,
  sku: 'KAF-1',
  name: 'Kafel',
  category: 'Kafel',
  unit: 'm2',
  price: 80000,
  costPrice: 50000,
  stock: 100,
);

void main() {
  late AppRepositories repos;
  late CartController cart;

  setUp(() {
    final store = MockStore();
    repos = AppRepositories(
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
    cart = CartController(repos.sales);
  });

  test('Arzonlashtirish miqdorga ko‘paytirilib chegirmaga qo‘shiladi', () {
    cart.add(_tile, quantity: 10);
    final l = cart.lines.first;
    cart.setManualPrice(l, 75000);
    expect(cart.total, 750000);
    expect(cart.priceDiscount, 50000);
    expect(l.product.price, 80000);

    cart.update(l, quantity: 4);
    expect(cart.priceDiscount, 20000);

    // Umumiy chegirma qalamcha chegirmasini o'zgartirmaydi
    applyCartDiscount(cart.lines, 10000);
    expect(cart.total, closeTo(290000, 0.01));
    expect(cart.priceDiscount, 20000);

    cart.setManualPrice(l, l.basePrice);
    expect(l.manualPrice, isNull);
    expect(cart.total, 320000);
  });

  test('Qimmatlashtirish va xizmat narxi chegirma hisoblanmaydi', () {
    cart.add(_tile, quantity: 2);
    final l = cart.lines.first;
    cart.setManualPrice(l, 90000);
    expect(l.isPriceRaised, isTrue);
    expect(cart.priceDiscount, 0);
    cart.update(l, unitPriceOverride: 60000);
    expect(l.isPriceLowered, isFalse);
    expect(cart.priceDiscount, 0);
  });

  test('Kutishga qo‘yilgan va saqlangan savatda narx qoladi', () {
    cart.add(_tile, quantity: 2);
    cart.setManualPrice(cart.lines.first, 70000);
    expect(CartLine.fromJson(cart.lines.first.toJson()).priceDiscount, 20000);
    cart.holdCurrentCart();
    cart.restoreHeldCart(cart.heldCarts.first);
    expect(cart.priceDiscount, 20000);
  });

  testWidgets('Qalamcha oynasi, border rangi va to‘lov chegirmasi',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    cart.add(_tile, quantity: 10);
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

    bool hasBorder(Color c) =>
        tester.widgetList<Container>(find.byType(Container)).any((w) {
          final d = w.decoration;
          return d is BoxDecoration &&
              d.border is Border &&
              (d.border! as Border).top.color == c &&
              (d.border! as Border).top.width == 1.8;
        });
    final price = find.widgetWithText(TextField, 'Sotish narxi (1 m² uchun)');
    final deduct =
        find.widgetWithText(TextField, 'Jami chegirma (10 m² uchun)');

    // Qimmatlashtirish: yashil
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pumpAndSettle();
    await tester.enterText(price, '85000');
    await tester.tap(find.text('Saqlash'));
    await tester.pumpAndSettle();
    expect(hasBorder(const Color(0xFF10B981)), isTrue);
    expect(find.textContaining('Chegirma: -'), findsNothing);

    // Arzonlashtirish: qizil, ikki maydon o'zaro bog'liq
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pumpAndSettle();
    await tester.enterText(price, '75000');
    expect(tester.widget<TextField>(deduct).controller!.text, '50000');
    await tester.enterText(deduct, '100000');
    expect(tester.widget<TextField>(price).controller!.text, '70000');
    await tester.tap(find.text('Saqlash'));
    await tester.pumpAndSettle();
    expect(hasBorder(AppColors.danger), isTrue);
    expect(cart.total, 700000);
    expect(find.textContaining('Chegirma: -'), findsNWidgets(2));

    // Tannarxdan (50 000) past narx saqlanmaydi
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pumpAndSettle();
    await tester.enterText(price, '49000');
    await tester.tap(find.text('Saqlash'));
    await tester.pumpAndSettle();
    expect(find.text('Tannarxdan past narxda sotib bo‘lmaydi'), findsOneWidget);
    await tester.tap(find.text('Bekor'));
    await tester.pumpAndSettle();
    expect(cart.total, 700000);

    await tester.tap(find.text('To‘lovni qabul qilish'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mahsulot narxidan: -'), findsOneWidget);

    // To'lov oynasidagi chegirma ham tannarxdan pastga tushirolmaydi
    final add = find.widgetWithText(ElevatedButton, 'Chegirma');
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Chegirma summasi (so‘m)'), '250000');
    await tester.pumpAndSettle();
    final confirm = find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(FilledButton));
    await tester.tap(confirm.last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Chegirma juda katta'), findsOneWidget);
    expect(cart.lines, hasLength(1));
    expect(cart.total, 700000);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tannarxdan past mahsulot savatda bo‘lsa to‘lov bloklanadi',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    cart.add(_tile, quantity: 1);
    cart.setManualPrice(cart.lines.first, 49000);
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
    expect(find.textContaining('sotish bloklangan'), findsOneWidget);
    await tester.tap(find.text('To‘lovni qabul qilish'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('Kichik noutbuk ekranida sortli savat qatori sig‘adi',
      (tester) async {
    tester.view.physicalSize = const Size(1024, 620);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final auth = AuthController(repos.auth);
    await auth.login('admin', 'admin123', Role.admin);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AppRepositories>.value(value: repos),
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider<CartController>.value(value: cart),
        ChangeNotifierProvider(create: (_) => CurrencyController()),
      ],
      child: const MaterialApp(
          home: HomeShell(
              user: AppUser(
                  id: 1, username: 'admin', fullName: 'A', role: Role.admin))),
    ));
    await tester.pump(const Duration(milliseconds: 500));
    cart.add(_tile, quantity: 2, sort: '1.5');
    cart.setManualPrice(cart.lines.first, 75000);
    await tester.tap(find.text('Savdo (POS)').first);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('1.5-sort'), findsWidgets);
    expect(find.byIcon(Icons.edit_rounded), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
