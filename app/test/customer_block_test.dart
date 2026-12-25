import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/state/auth_controller.dart';
import 'package:stonex_erp/state/cart_controller.dart';
import 'package:stonex_erp/state/currency_controller.dart';
import 'package:stonex_erp/ui/customers_screen.dart';
import 'package:stonex_erp/ui/pos_screen.dart';

AppRepositories _repos(MockStore store) => AppRepositories(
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

void main() {
  testWidgets('Admin mijozni bloklaydi, "Bloklanganlar" filtrida ko‘rinadi', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final repos = _repos(MockStore());
    final auth = AuthController(repos.auth);
    await auth.login('admin', 'admin12345', Role.admin);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AppRepositories>.value(value: repos),
        ChangeNotifierProvider.value(value: auth),
      ],
      child: const MaterialApp(home: Scaffold(body: CustomersScreen())),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Bloklangan'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('block_1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Qarzini to‘lamadi');
    await tester.tap(find.widgetWithText(FilledButton, 'Bloklash'));
    await tester.pumpAndSettle();

    expect(find.text('Bloklangan'), findsOneWidget);
    expect(find.textContaining('Qarzini to‘lamadi'), findsOneWidget);
    final blocked = await repos.customers.getCustomer(1);
    expect(blocked.isBlocked, isTrue);

    await tester.tap(find.text('Bloklanganlar'));
    await tester.pumpAndSettle();
    expect(find.text('Sardor Qodirov'), findsOneWidget);
    expect(find.text('Farhod Usta'), findsNothing);

    // Blokdan chiqarish
    await tester.tap(find.byKey(const ValueKey('block_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Blokdan chiqarish'));
    await tester.pumpAndSettle();
    expect((await repos.customers.getCustomer(1)).isBlocked, isFalse);
  });

  testWidgets('Admin bo‘lmagan xodimda bloklash tugmasi yo‘q', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final repos = _repos(MockStore());
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AppRepositories>.value(value: repos),
        ChangeNotifierProvider(create: (_) => AuthController(repos.auth)),
      ],
      child: const MaterialApp(home: Scaffold(body: CustomersScreen())),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('block_1')), findsNothing);
  });

  testWidgets('Kassada bloklangan mijozga savdo qilib bo‘lmaydi', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = MockStore();
    final repos = _repos(store);
    await repos.customers.blockCustomer(1, reason: 'Qarzdor');
    final cart = CartController(repos.sales);
    cart.add(const Product(
        id: 1, sku: 'B-1', name: 'Kafel', category: 'Kafel', unit: 'm2',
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

    final nameField = find.widgetWithText(TextField, 'Mijoz Ism-Familiyasi');
    await tester.ensureVisible(nameField);
    await tester.enterText(nameField, 'sardor qodirov');
    await tester.pump();
    final ok = find.text('Tasdiqlash');
    await tester.ensureVisible(ok);
    await tester.tap(ok);
    await tester.pumpAndSettle();

    expect(find.textContaining('bloklangan'), findsWidgets);
    expect(cart.lines, hasLength(1)); // savdo amalga oshmadi
    // Server (mock) ham rad etadi
    await expectLater(
        repos.sales.createSale(lines: cart.lines, paidAmount: 100000, customerId: 1),
        throwsA(isA<Exception>()));
  });
}
