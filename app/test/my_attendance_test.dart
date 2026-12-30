import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/ui/my_attendance_screen.dart';

void main() {
  Future<(AppRepositories, AppUser)> setup() async {
    final store = MockStore();
    final repos = AppRepositories(
      auth: MockAuthRepository(store), products: MockProductRepository(store),
      sales: MockSalesRepository(store), finance: MockFinanceRepository(store),
      production: MockProductionRepository(store), users: MockUserRepository(store),
      stock: MockStockRepository(store), notifications: MockNotificationRepository(store),
      customers: MockCustomerRepository(store), attendance: MockAttendanceRepository(store),
      deliveries: MockDeliveryRepository(store),
    );
    final worker = (await repos.users.list()).firstWhere((u) => u.role != Role.admin && u.role != Role.master);
    final now = DateTime.now();
    final m = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    await repos.attendance.paySalary(worker.id, m, 250000);
    return (repos, worker);
  }

  for (final size in const [Size(1280, 900), Size(360, 760)]) {
    testWidgets('Xodim kabineti → Davomat: kunlar, ishlab topgani, olgani va qoldig‘i (${size.width.toInt()})',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (repos, worker) = await setup();
      await tester.pumpWidget(Provider<AppRepositories>.value(
        value: repos,
        child: MaterialApp(home: Scaffold(body: MyAttendanceScreen(user: worker))),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Davomat'), findsOneWidget);
      expect(find.text(worker.fullName), findsOneWidget);
      for (final k in ['kpi_days', 'kpi_earned', 'kpi_paid', 'kpi_remaining']) {
        expect(find.byKey(ValueKey(k)), findsOneWidget);
      }
      expect(find.text('Oy oxirida oladigan puli'), findsWidgets);
      // Ish orasida olgan puli kartada va hisob-kitobda ko'rinadi
      final paidText = find.descendant(
          of: find.byKey(const ValueKey('kpi_paid')), matching: find.text('− 250 000 so‘m'));
      expect(paidText, findsOneWidget);
      expect(tester.widget<Text>(paidText).style?.color, const Color(0xFFEF4444)); // qizil
      final r = (await repos.attendance.mySalary(
              month: '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}',
              userId: worker.id))
          .report;
      expect(r.remainingSalary, closeTo((r.netSalary - r.paidAmount).clamp(0, double.infinity), 1));

      // Keyingi oyga o'tib bo'lmaydi (kelajak), oldingi oyga o'tiladi
      await tester.tap(find.byKey(const ValueKey('my_att_prev')));
      await tester.pumpAndSettle();
      expect(find.text('Qolgan puli'), findsWidgets);
      expect(tester.takeException(), isNull);

      // Telefondagi kirish QR kodi
      await tester.tap(find.byKey(const ValueKey('open_entry_qr')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('my_entry_qr')), findsOneWidget);
      expect(find.textContaining('soniyadan keyin yangilanadi'), findsOneWidget);
      await tester.pump(const Duration(seconds: 16));
      expect(find.byKey(const ValueKey('my_entry_qr')), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
    });
  }
}
