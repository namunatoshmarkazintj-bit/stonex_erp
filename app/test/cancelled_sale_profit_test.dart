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
import 'package:stonex_erp/ui/dashboard_screen.dart';

class _FixedSales extends MockSalesRepository {
  _FixedSales(super.store, this.fixed);
  final List<SaleResult> fixed;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);

  @override
  Future<List<SaleResult>> listSales(
          {int limit = 200, String? status, int? customerId}) async =>
      fixed;
}

void main() {
  testWidgets('Bekor qilingan chek bosh oynadagi foydani minusga tushirmaydi',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = MockStore();
    final p = store.products.firstWhere((x) => x.costPrice > 0);
    SaleResult sale(int id, String status, double qty, double total) =>
        SaleResult.fromJson({
          'id': id,
          'total': total,
          'paid': total,
          'debt': 0,
          'status': status,
          'created_at': DateTime.now().toIso8601String(),
          'items': [
            {
              'product_id': p.id,
              'product_name': p.name,
              'quantity': qty,
              'unit_price': p.price,
              'line_total': qty * p.price,
            }
          ],
        });
    // Server bekor qilingan chekda summani 0 qiladi, qatorlar esa qoladi
    final sales = _FixedSales(store, [
      sale(901, 'completed', 1, p.price),
      sale(902, 'cancelled', 10, 0),
    ]);

    final repos = AppRepositories(
      auth: MockAuthRepository(store),
      products: MockProductRepository(store),
      sales: sales,
      finance: MockFinanceRepository(store),
      production: MockProductionRepository(store),
      users: MockUserRepository(store),
      stock: MockStockRepository(store),
      notifications: MockNotificationRepository(store),
      customers: MockCustomerRepository(store),
      attendance: MockAttendanceRepository(store),
      deliveries: MockDeliveryRepository(store),
    );
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AppRepositories>.value(value: repos),
        ChangeNotifierProvider(create: (_) => AuthController(repos.auth)),
        ChangeNotifierProvider(create: (_) => CartController(repos.sales)),
        ChangeNotifierProvider(create: (_) => CurrencyController()),
        ChangeNotifierProvider(create: (_) => ThemeController()),
      ],
      child: const MaterialApp(home: Scaffold(body: DashboardScreen())),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Bugun').first);
    await tester.pump(const Duration(milliseconds: 500));

    final pct = (p.price - p.costPrice) / p.price * 100;
    expect(find.textContaining('zarar'), findsNothing);
    expect(find.textContaining('+${pct.toStringAsFixed(1)}%'), findsOneWidget);
  });
}
