import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/core/config.dart';
import 'package:stonex_erp/core/sms.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/ui/debts_screen.dart';

SaleResult _sale(int id, String? phone,
        {List<(int, String, double)> items = const [],
        String status = 'completed',
        String? due = '25.12.2026'}) =>
    SaleResult.fromJson({
      'id': id,
      'total': 500000,
      'paid': 100000,
      'debt': 400000,
      'status': status,
      'note': due == null ? null : '[Nasiya muddati: $due]',
      'created_at': '2026-12-01T10:00:00',
      'customer': {'id': id, 'name': 'Ali G‘aniyev', 'phone': phone},
      'items': [
        for (final (pid, name, q) in items)
          {
            'product_id': pid,
            'product_name': name,
            'quantity': q,
            'unit_price': 1000,
            'line_total': q * 1000,
          }
      ],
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

  const units = {1: 'm2', 2: 'qop'};

  test('SMS matni kelishilgan tartibda va oddiy belgilardan iborat', () {
    final sale = _sale(197, '901234567', due: '25.12.2099', items: [
      (1, 'YONGXIN (2) [2-sort] (68 pachka)', 97.92),
      (2, 'Kafel yelimi [1.2 × 0.6 m]', 3),
      (3, 'Qaytarilgan tovar', 0),
    ]);
    final text = SmsReminder.plain(SmsReminder.saleLetter(sale, units));
    // Korxona nomi va telefoni brendga bog'liq (NTJ / Namuna Kafel)
    final company = SmsReminder.plain(CompanyInfo.name);
    final phone = SmsReminder.plain(CompanyInfo.primaryPhone);
    expect(text, '''
Assalomu alaykum, hurmatli Ali G'aniyev!

Sizga $company tomonidan eslatma.

01.12.2026 sanasidagi #197-sonli xaridingiz bo'yicha 400 000 so'm to'lov qoldig'i mavjud.

Olingan mahsulotlar:
- YONGXIN (2) 2-sort (68 pachka) - 97.92 m2
- Kafel yelimi - 3 qop

To'lov muddati: 25.12.2099.

Imkoningiz bo'lganda, to'lovni belgilangan muddatda amalga oshirishingizni so'raymiz.

Hamkorligingiz uchun rahmat!
$company
Tel: $phone''');
    expect(text.runes.every((r) => r < 128), isTrue);
    final uri = SmsReminder.uri('+998901234567', text);
    expect(uri.path, '+998901234567');
    expect(uri.queryParameters['body'], text);
  });

  test('Muddati o‘tgan yoki belgilanmagan qarzda matn mos o‘zgaradi', () {
    final late = SmsReminder.saleLetter(_sale(1, null, due: '01.01.2020'));
    expect(late, contains('To‘lov muddati 01.01.2020 kuni tugagan.'));
    expect(late, isNot(contains('belgilangan muddatda')));
    final none = SmsReminder.saleLetter(_sale(1, null, due: null));
    expect(none, isNot(contains('To‘lov muddati')));
    expect(none, isNot(contains('Olingan mahsulotlar')));
  });

  test('Qisman qaytgan chekda nomdagi eski miqdor chiqmaydi', () {
    final part = _sale(198, null,
        items: [(1, 'YONGXIN (68 pachka)', 10)], status: 'partially_returned');
    expect(SmsReminder.itemLines(part, units), ['- YONGXIN - 10 m²']);
  });

  test('Umumiy eslatmada barcha cheklar, uzun ro‘yxat qisqaradi', () {
    final a = _sale(1, null, items: [(1, 'Granit', 2)]);
    final b =
        _sale(2, null, items: [for (var i = 0; i < 10; i++) (9, 'T$i', 1)]);
    final text = SmsReminder.totalLetter('Ali', [a, b], units);
    expect(text, contains('2 ta xaridingiz bo‘yicha jami 800 000 so‘m'));
    expect(text, contains('№1 (01.12.2026):\n- Granit - 2 m²\n№2 (01.12.2026):'));
    expect(text, contains('va yana 3 ta mahsulot'));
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
