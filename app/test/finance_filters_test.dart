import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/state/auth_controller.dart';
import 'package:stonex_erp/state/cart_controller.dart';
import 'package:stonex_erp/state/currency_controller.dart';
import 'package:stonex_erp/state/theme_controller.dart';
import 'package:stonex_erp/ui/finance_screen.dart';

void main() {
  testWidgets('Moliya jurnali: qidiruv va 2 tugma bir xil balandlikda, menyu belgili', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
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
    final auth = AuthController(repos.auth);
    await auth.login('admin', 'admin12345', Role.admin);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AppRepositories>.value(value: repos),
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider(create: (_) => CartController(repos.sales)),
        ChangeNotifierProvider(create: (_) => CurrencyController()),
        ChangeNotifierProvider(create: (_) => ThemeController()),
      ],
      child: const MaterialApp(home: Scaffold(body: FinanceScreen())),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('📋 Kirim-chiqimlar jurnali'));
    await tester.pumpAndSettle();

    final search = find.widgetWithText(TextField, 'Izoh, kategoriya yoki mas’ul bo‘yicha qidiruv...');
    final type = find.byKey(const ValueKey('finance_type_menu'));
    final period = find.byKey(const ValueKey('finance_period_menu'));
    final h = tester.getSize(search).height;
    expect(h, 44);
    expect(tester.getSize(type).height, h);
    expect(tester.getSize(period).height, h);
    expect(tester.getTopLeft(type).dy, tester.getTopLeft(search).dy); // bir qatorda tekis
    // Ko'rinadigan chegara (InputDecorator) ham to'liq 44: tugmalar pastroq ko'rinmasin
    final border = find.descendant(of: search, matching: find.byType(InputDecorator));
    expect(tester.getSize(border).height, h);
    expect(tester.getTopLeft(border).dy, tester.getTopLeft(type).dy);

    await tester.tap(type);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_upward_rounded), findsWidgets); // menyuda belgilar
    await tester.tap(find.text('Faqat Chiqimlar').last);
    await tester.pumpAndSettle();
    expect(find.descendant(of: type, matching: find.text('Faqat Chiqimlar')), findsOneWidget);

    await tester.tap(period);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bugun').last);
    await tester.pumpAndSettle();
    expect(find.descendant(of: period, matching: find.text('Bugun')), findsOneWidget);
  });

  testWidgets('Chiqim oynasi: sarlavhada Oylik to‘lash yo‘q, kategoriya menyusi, bonus uchun ishchi tanlanadi', (tester) async {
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
    final auth = AuthController(repos.auth);
    await auth.login('admin', 'admin12345', Role.admin);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AppRepositories>.value(value: repos),
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider(create: (_) => CartController(repos.sales)),
        ChangeNotifierProvider(create: (_) => CurrencyController()),
        ChangeNotifierProvider(create: (_) => ThemeController()),
      ],
      child: const MaterialApp(home: Scaffold(body: FinanceScreen())),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Oylik to‘lash'), findsNothing); // sarlavhadan olib tashlangan
    expect(find.text('+ Chiqim / Kirim'), findsOneWidget);

    final saved = FinanceTransactionDialog.show(tester.element(find.byType(FinanceScreen)));
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('finance_category_menu'));
    expect(menu, findsOneWidget);
    expect(find.byKey(const ValueKey('bonus_employee_menu')), findsNothing);

    await tester.tap(menu);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.emoji_events_rounded), findsWidgets);
    await tester.tap(find.text('Mukofot / Bonus').last);
    await tester.pumpAndSettle();
    expect(find.descendant(of: menu, matching: find.text('Mukofot / Bonus')), findsOneWidget);
    final emp = find.byKey(const ValueKey('bonus_employee_menu'));
    expect(emp, findsOneWidget);
    expect(find.textContaining('Xodimlarni tanlang'), findsNothing); // oylik ro'yxati emas

    // Ishchi tanlamasdan saqlab bo'lmaydi
    await tester.enterText(find.widgetWithText(TextField, '0'), '300000');
    await tester.tap(find.text('Kiritish'));
    await tester.pumpAndSettle();
    expect(find.text('Mukofot kimga berilayotganini tanlang'), findsOneWidget);

    final users = (await repos.users.list()).where((u) => u.role != Role.admin && u.role != Role.master).toList();
    final target = users.first;
    await tester.tap(emp);
    await tester.pumpAndSettle();
    await tester.tap(find.text(target.fullName).last);
    await tester.pumpAndSettle();
    expect(find.descendant(of: emp, matching: find.text(target.fullName)), findsOneWidget);

    await tester.tap(find.text('Kiritish'));
    await tester.pumpAndSettle();
    expect(await saved, true);
    final txs = await repos.finance.listTransactions();
    final bonus = txs.firstWhere((t) => t.category == 'Mukofot / Bonus' && t.amount == 300000);
    expect(bonus.note, startsWith('Mukofot: ${target.fullName} ('));
  });

  testWidgets('Oylik to‘lash: bir marta to‘lov bir marta yoziladi (ikki baravar emas)', (tester) async {
    tester.view.physicalSize = const Size(1400, 1100);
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
    final worker = (await repos.users.list()).firstWhere((u) => u.role == Role.ishchi);
    final now = DateTime.now();
    final month = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final before = (await repos.finance.listTransactions()).length;
    await tester.pumpWidget(Provider<AppRepositories>.value(
      value: repos,
      child: MaterialApp(home: Builder(builder: (ctx) => Scaffold(
          body: Center(child: TextButton(
              onPressed: () => FinanceTransactionDialog.show(ctx,
                  initialCategory: 'Ish haqi / Avans', initialType: 'expense',
                  initialUserId: worker.id, initialAmount: 400000),
              child: const Text('och')))))),
    ));
    await tester.tap(find.text('och'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kiritish'));
    await tester.pumpAndSettle();

    final txs = await repos.finance.listTransactions();
    expect(txs.length, before + 1);
    expect(store.paidSalaries.values.fold(0.0, (a, b) => a + b), 0); // alohida «oylik to'landi» yozuvi yo'q
    final me = await repos.attendance.mySalary(month: month, userId: worker.id);
    expect(me.report.paidAmount, 400000);
  });
}
