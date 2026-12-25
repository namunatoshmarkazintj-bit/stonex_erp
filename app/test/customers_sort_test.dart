import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/state/auth_controller.dart';
import 'package:stonex_erp/ui/customers_screen.dart';

const _people = [
  Customer(id: 1, name: 'vali', totalSpent: 500000, salesCount: 2),
  Customer(id: 2, name: 'Akmal', totalSpent: 2500000, salesCount: 5),
  Customer(id: 3, name: 'Bobur', totalSpent: 0),
  Customer(id: 4, name: 'Zafar', totalSpent: 1200000, salesCount: 3),
  Customer(id: 5, name: 'Dilshod', totalSpent: 500000, salesCount: 4),
];

class _Customers implements CustomerRepository {
  @override
  Future<List<Customer>> listCustomers({String? query}) async => _people;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<String> _names(List<Customer> l) => [for (final c in l) c.name];

void main() {
  test('Ko‘pdan kamga, kamdan ko‘pga va A–Z saralash', () {
    expect(_names(sortCustomers(_people, CustomerSort.most)),
        ['Akmal', 'Zafar', 'Dilshod', 'vali', 'Bobur']); // teng summada ko'p savdo oldin
    expect(_names(sortCustomers(_people, CustomerSort.least)),
        ['Bobur', 'vali', 'Dilshod', 'Zafar', 'Akmal']);
    expect(_names(sortCustomers(_people, CustomerSort.az)),
        ['Akmal', 'Bobur', 'Dilshod', 'vali', 'Zafar']); // katta-kichik harf farqlanmaydi
    expect(_names(_people).first, 'vali'); // asl ro'yxat o'zgarmaydi
  });

  testWidgets('Mijozlar bo‘limida reyting va saralash tugmalari', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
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
      customers: _Customers(),
      attendance: MockAttendanceRepository(store),
      deliveries: MockDeliveryRepository(store),
    );
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AppRepositories>.value(value: repos),
        ChangeNotifierProvider(create: (_) => AuthController(repos.auth)),
      ],
      child: const MaterialApp(home: Scaffold(body: CustomersScreen())),
    ));
    await tester.pumpAndSettle();

    double y(String name) => tester.getTopLeft(find.text(name)).dy;
    // Sukut bo'yicha: eng ko'p xarid qilganlar tepada, 1-3 o'rin belgilari bilan
    expect(y('Akmal') < y('Zafar') && y('Zafar') < y('Dilshod'), isTrue);
    expect(find.byKey(const ValueKey('rank_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('rank_4')), findsOneWidget);
    expect(find.byKey(const ValueKey('rank_5')), findsNothing); // xaridsiz mijozga o'rin berilmaydi

    Future<void> pick(String item) async {
      await tester.tap(find.byKey(const ValueKey('customer_sort_menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item).last);
      await tester.pumpAndSettle();
    }

    expect(find.text('Ko‘pdan kamga'), findsOneWidget); // tugmada tanlangan saralash
    await pick('Ism: A dan Z gacha');
    expect(find.text('A dan Z gacha'), findsOneWidget);
    expect(y('Akmal') < y('Bobur') && y('Bobur') < y('Dilshod'), isTrue);
    expect(find.byKey(const ValueKey('rank_1')), findsNothing);

    await pick('Xarid: Kamdan ko‘pga');
    expect(y('Bobur') < y('Akmal'), isTrue);
  });
}
