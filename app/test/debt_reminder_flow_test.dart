import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/core/sms.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/ui/debts_screen.dart';

SaleResult _sale(int id, String due, {int count = 0, DateTime? last}) =>
    SaleResult(
      id: id,
      total: 500000,
      paid: 100000,
      debt: 400000,
      note: '[Nasiya muddati: $due]',
      customerName: 'Ali $id',
      customerPhone: '+998901234567',
      createdAt: DateTime(2026, 12, 1),
      reminderCount: count,
      lastReminderAt: last,
    );

/// Eslatmalarni server kabi hisoblaydi: faqat yuborilgani (sent) soniga qo'shiladi.
class _Debts extends MockSalesRepository {
  _Debts(super.store, this.debts);
  List<SaleResult> debts;
  final calls = <(List<int>, bool, String)>[];

  @override
  Future<List<SaleResult>> listDebts() async => debts;

  @override
  Future<void> recordReminder(List<int> saleIds,
      {required bool sent, String channel = 'sms'}) async {
    calls.add((saleIds, sent, channel));
    if (!sent) return;
    debts = [
      for (final s in debts)
        saleIds.contains(s.id)
            ? s.copyWith(
                reminderCount: s.reminderCount + 1,
                lastReminderAt: DateTime.now())
            : s
    ];
  }
}

String _d(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

void main() {
  final now = DateTime(2026, 12, 23, 10);

  test(
      'Xabar holati: kuni kelgan/o‘tgan — kerak; 2 kun ichida berilgan — berilgan',
      () {
    // muddati hali kelmagan — hech qaysi toifa emas
    expect(debtReminderState(_sale(1, '25.12.2026'), now: now), isNull);
    // bugun to'lanadi, hali xabar yo'q — kerak
    expect(debtReminderState(_sale(2, '23.12.2026'), now: now), 'need');
    // muddati o'tgan, kecha xabar berilgan — berilgan
    expect(
        debtReminderState(
            _sale(3, '20.12.2026', count: 1, last: DateTime(2026, 12, 22, 18)),
            now: now),
        'done');
    // muddati o'tgan, oxirgi xabardan 2 kun o'tdi — yana kerak
    expect(
        debtReminderState(
            _sale(4, '20.12.2026', count: 2, last: DateTime(2026, 12, 21, 9)),
            now: now),
        'need');
    // muddatsiz chek — toifaga kirmaydi
    expect(
        debtReminderState(SaleResult(id: 5, total: 10, paid: 0, debt: 10),
            now: now),
        isNull);
  });

  Future<_Debts> pump(WidgetTester tester, List<SaleResult> debts) async {
    final old = SmsReminder.launcher;
    SmsReminder.launcher = (u) async => true;
    addTearDown(() => SmsReminder.launcher = old);
    final s = MockStore();
    final repo = _Debts(s, debts);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<AppRepositories>.value(
          value: AppRepositories(
            auth: MockAuthRepository(s),
            products: MockProductRepository(s),
            sales: repo,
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
    return repo;
  }

  testWidgets(
      'SMS yuborildi — «Xabar berilgan» ga o‘tadi, soni ko‘rinadi; ketmay qolgani hisoblanmaydi',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final today = DateTime.now();
    final repo = await pump(tester, [
      _sale(301, _d(today.subtract(const Duration(days: 3)))),
    ]);
    expect(find.text('Xabar berilishi kerak (1)'), findsOneWidget);
    expect(find.text('Xabar berilgan (0)'), findsOneWidget);
    expect(find.text('Hali xabar berilmagan — xabar berish kerak'),
        findsOneWidget);

    // 1) SMS ketmay qoldi — hisoblanmaydi
    await tester.ensureVisible(find.text('SMS yozish'));
    await tester.tap(find.text('SMS yozish'));
    await tester.pumpAndSettle();
    expect(find.text('Xabar yuborildimi?'), findsOneWidget);
    await tester.tap(find.text('Yo‘q, ketmadi'));
    await tester.pumpAndSettle();
    expect((repo.calls.last.$1.first, repo.calls.last.$2, repo.calls.last.$3),
        (301, false, 'sms'));
    expect(find.text('Xabar berilishi kerak (1)'), findsOneWidget);

    // 2) SMS yuborildi — «Xabar berilgan» (1 marta)
    await tester.ensureVisible(find.text('SMS yozish'));
    await tester.tap(find.text('SMS yozish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ha, yuborildi'));
    await tester.pumpAndSettle();
    expect((repo.calls.last.$1.first, repo.calls.last.$2, repo.calls.last.$3),
        (301, true, 'sms'));
    expect(find.text('Xabar berilgan (1)'), findsOneWidget);
    expect(find.text('Xabar berilishi kerak (0)'), findsOneWidget);
    expect(find.textContaining('Xabar berilgan: 1 marta'), findsOneWidget);

    // 3) Filtr: «Xabar berilishi kerak» — bo'sh
    await tester.tap(find.text('Xabar berilishi kerak (0)'));
    await tester.pumpAndSettle();
    expect(find.text('SMS yozish'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
