import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/core/sms.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/ui/debts_screen.dart';

SaleResult _sale(int id, String? phone) => SaleResult.fromJson({
      'id': id,
      'total': 500000,
      'paid': 100000,
      'debt': 400000,
      'status': 'completed',
      'note': '[Nasiya muddati: 25.12.2026]',
      'created_at': '2026-12-01T10:00:00',
      'customer': {'id': id, 'name': 'Ali G‘aniyev', 'phone': phone},
      'items': const [],
    });

class _Debts extends MockSalesRepository {
  _Debts(super.store, this.debts);
  final List<SaleResult> debts;
  @override
  Future<List<SaleResult>> listDebts() async => debts;
}

void main() {
  test('Telefon raqami to‘liq xalqaro ko‘rinishga keltiriladi', () {
    for (final raw in [
      '+998 90 123-45-67',
      '998901234567',
      '901234567',
      '(90) 123 45 67',
      '90 123 45 67, 93 111 22 33',
    ]) {
      expect(SmsReminder.normalizePhone(raw), '+998901234567', reason: raw);
    }
    expect(SmsReminder.normalizePhone(null), isNull);
    expect(SmsReminder.normalizePhone('123'), isNull);
  });

  test('SMS matni qisqa va oddiy belgilardan iborat', () {
    final text = SmsReminder.saleText(_sale(290, '901234567'));
    expect(text, contains('#290'));
    expect(text, contains('400 000'));
    expect(text, contains('25.12.2026'));
    expect(text.runes.every((r) => r < 128), isTrue, reason: text);
    expect(text.length, lessThanOrEqualTo(306)); // ko'pi bilan 2 ta SMS
    final uri = SmsReminder.uri('+998901234567', text);
    expect(uri.scheme, 'sms');
    expect(uri.path, '+998901234567');
    expect(uri.queryParameters['body'], text);
  });

  Future<List<Uri>> tapSms(WidgetTester tester, String? phone) async {
    final opened = <Uri>[];
    final old = SmsReminder.launcher;
    SmsReminder.launcher = (u) async {
      opened.add(u);
      return true;
    };
    addTearDown(() => SmsReminder.launcher = old);
    final s = MockStore();
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AppRepositories>.value(
          value: AppRepositories(
            auth: MockAuthRepository(s),
            products: MockProductRepository(s),
            sales: _Debts(s, [_sale(290, phone)]),
            finance: MockFinanceRepository(s),
            production: MockProductionRepository(s),
            users: MockUserRepository(s),
            stock: MockStockRepository(s),
            notifications: MockNotificationRepository(s),
            customers: MockCustomerRepository(s),
            attendance: MockAttendanceRepository(s),
            deliveries: MockDeliveryRepository(s),
          ),
        ),
      ],
      child: const MaterialApp(home: Scaffold(body: DebtsScreen())),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('SMS yozish'));
    await tester.tap(find.text('SMS yozish'));
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('Telefonda tugma mijoz raqamiga SMS oynasini ochadi',
      (tester) async {
    final opened = await tapSms(tester, '90 123 45 67');
    expect(opened, hasLength(1));
    expect(opened.single.path, '+998901234567');
    expect(opened.single.queryParameters['body'], contains('400 000'));
    expect(find.byType(SnackBar), findsNothing);
  }, variant: const TargetPlatformVariant(
          {TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('Raqam yo‘q bo‘lsa SMS ochilmaydi, xabar chiqadi',
      (tester) async {
    expect(await tapSms(tester, null), isEmpty);
    expect(find.textContaining('telefon raqami yo‘q'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
