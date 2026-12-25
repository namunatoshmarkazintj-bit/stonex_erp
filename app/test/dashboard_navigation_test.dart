import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/data/work_state_store.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/state/auth_controller.dart';
import 'package:stonex_erp/state/cart_controller.dart';
import 'package:stonex_erp/state/currency_controller.dart';
import 'package:stonex_erp/state/theme_controller.dart';
import 'package:stonex_erp/ui/dashboard_screen.dart';
import 'package:stonex_erp/ui/finance_screen.dart';
import 'package:stonex_erp/ui/home_shell.dart';
import 'package:stonex_erp/ui/pos_screen.dart';
import 'package:stonex_erp/ui/sales_history_screen.dart';
import 'package:stonex_erp/ui/debts_screen.dart';
import 'package:stonex_erp/ui/production_screen.dart';

AppRepositories _makeRepos() {
  final store = MockStore();
  return AppRepositories(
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
}

void main() {
  testWidgets('Asosiy oyna kartalari va tezkor tugmalar to‘g‘ri bo‘lim kalitlarini yuboradi', (tester) async {
    tester.view.physicalSize = const Size(1440, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final repos = _makeRepos();
    final authCtrl = AuthController(repos.auth);
    await authCtrl.login('admin', 'admin123', Role.admin);
    final navLog = <String>[];

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppRepositories>.value(value: repos),
          ChangeNotifierProvider.value(value: authCtrl),
          ChangeNotifierProvider(create: (_) => CartController(repos.sales)),
          ChangeNotifierProvider(create: (_) => CurrencyController()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: DashboardScreen(onNavigateLabel: navLog.add),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // Top 4 stat cards
    await tester.tap(find.text('Jami Savdolar (Daromad)'));
    await tester.tap(find.text('Kassaga Tushgan Pul'));
    await tester.tap(find.text('Qarzdorlik (Nasiya)'));
    await tester.tap(find.text('Sof Foyda'));

    // Ombor Holati va Mahsulotlar -> "Barchasi →"
    await tester.ensureVisible(find.text('Barchasi →'));
    await tester.tap(find.text('Barchasi →'));

    // Savdolar & Buyurtmalar -> "Savdoga o‘tish" (sotuvlar bo‘sh bo‘lganda) yoki "Barchasi (...)"
    final goPos = find.text('Savdoga o‘tish');
    if (goPos.evaluate().isNotEmpty) {
      await tester.ensureVisible(goPos.first);
      await tester.tap(goPos.first);
    }

    // Topshiriqlar Nazorati -> "Barcha topshiriqlar"
    await tester.ensureVisible(find.text('Barcha topshiriqlar'));
    await tester.tap(find.text('Barcha topshiriqlar'));

    expect(
      navLog,
      [
        'Savdolar',
        'Moliya',
        'Nasiyalar',
        'Moliya',
        'Ombor',
        if (goPos.evaluate().isNotEmpty) 'Savdo (POS)',
        'Ishlab chiqarish',
      ],
    );
  });

  testWidgets('HomeShell ichida Asosiy oyna kartalari Savdo (POS) ga emas, tegishli sahifalarga o‘tadi', (tester) async {
    tester.view.physicalSize = const Size(1440, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final repos = _makeRepos();
    final authCtrl = AuthController(repos.auth);
    await authCtrl.login('admin', 'admin123', Role.admin);
    final user = authCtrl.user!;
    WorkStateStore.clearTemporaryWorkState(user.id);
    addTearDown(() => WorkStateStore.clearTemporaryWorkState(user.id));

    Widget wrapShell() => MultiProvider(
          providers: [
            Provider<AppRepositories>.value(value: repos),
            ChangeNotifierProvider.value(value: authCtrl),
            ChangeNotifierProvider(create: (_) => CartController(repos.sales)),
            ChangeNotifierProvider(create: (_) => CurrencyController()),
            ChangeNotifierProvider(create: (_) => ThemeController()),
          ],
          child: MaterialApp(home: HomeShell(user: user)),
        );

    // 1. "Kassaga Tushgan Pul" -> FinanceScreen
    await tester.pumpWidget(wrapShell());
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (find.text('Kassaga Tushgan Pul').evaluate().isNotEmpty) break;
    }
    expect(find.byType(DashboardScreen), findsOneWidget);
    await tester.tap(find.text('Kassaga Tushgan Pul'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(FinanceScreen), findsOneWidget);
    expect(find.byType(PosScreen), findsNothing);

    // Asosiy oynaga qaytib: 2. "Jami Savdolar (Daromad)" -> SalesHistoryScreen
    await tester.tap(find.text('Asosiy oyna').first);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (find.text('Jami Savdolar (Daromad)').evaluate().isNotEmpty) break;
    }
    await tester.tap(find.text('Jami Savdolar (Daromad)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(SalesHistoryScreen), findsOneWidget);
    expect(find.byType(PosScreen), findsNothing);

    // Asosiy oynaga qaytib: 3. "Qarzdorlik (Nasiya)" -> DebtsScreen
    await tester.tap(find.text('Asosiy oyna').first);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (find.text('Qarzdorlik (Nasiya)').evaluate().isNotEmpty) break;
    }
    await tester.tap(find.text('Qarzdorlik (Nasiya)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(DebtsScreen), findsOneWidget);

    // Asosiy oynaga qaytib: 4. "Barcha topshiriqlar" -> ProductionScreen
    await tester.tap(find.text('Asosiy oyna').first);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (find.text('Barcha topshiriqlar').evaluate().isNotEmpty) break;
    }
    await tester.ensureVisible(find.text('Barcha topshiriqlar'));
    await tester.tap(find.text('Barcha topshiriqlar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ProductionScreen), findsOneWidget);
  });
}
