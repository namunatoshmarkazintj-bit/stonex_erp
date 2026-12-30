import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/ui/scanner_kiosk_screen.dart';
import 'package:stonex_erp/ui/staff_badge_dialog.dart';

AppRepositories _repos() {
  final store = MockStore();
  return AppRepositories(
    auth: MockAuthRepository(store), products: MockProductRepository(store),
    sales: MockSalesRepository(store), finance: MockFinanceRepository(store),
    production: MockProductionRepository(store), users: MockUserRepository(store),
    stock: MockStockRepository(store), notifications: MockNotificationRepository(store),
    customers: MockCustomerRepository(store), attendance: MockAttendanceRepository(store),
    deliveries: MockDeliveryRepository(store),
  );
}

void main() {
  for (final size in const [Size(1280, 900), Size(360, 760)]) {
    testWidgets('Skaner: 1-skan kirdi, 15 daqiqa ichidagi 2-skan hisoblanmaydi (${size.width.toInt()})',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final repos = _repos();
      final worker = (await repos.users.list()).firstWhere((u) => u.role == Role.ishchi);
      final code = (await repos.attendance.badge(worker.id)).code;

      await tester.pumpWidget(Provider<AppRepositories>.value(
        value: repos,
        child: const MaterialApp(home: Scaffold(body: ScannerKioskScreen())),
      ));
      await tester.pumpAndSettle();
      expect(find.text('QR kartani skanerga tuting'), findsOneWidget);
      // Elektr yo'q / skaner buzilganda: kamera bilan skanerlash tugmasi
      expect(find.byKey(const ValueKey('scan_camera')), findsOneWidget);

      // USB skaner: kodni yozadi va Enter bosadi
      await tester.enterText(find.byKey(const ValueKey('scan_input')), code);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('${worker.fullName} — KIRDI'), findsOneWidget);
      expect(find.text('Kirdi'), findsWidgets);

      await tester.enterText(find.byKey(const ValueKey('scan_input')), code);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('${worker.fullName} — CHIQDI'), findsOneWidget);
      expect(find.text('Hisoblanmadi'), findsNWidgets(2));

      await tester.enterText(find.byKey(const ValueKey('scan_input')), 'NKX1-begona');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Karta tanilmadi'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      expect(find.text('QR kartani skanerga tuting'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('QR karta oynasi: QR chiqadi, yangi karta eskisini almashtiradi', (tester) async {
    final repos = _repos();
    final worker = (await repos.users.list()).firstWhere((u) => u.role == Role.ishchi);
    final first = (await repos.attendance.badge(worker.id)).code;
    await tester.pumpWidget(Provider<AppRepositories>.value(
      value: repos,
      child: MaterialApp(home: Builder(builder: (ctx) {
        return Scaffold(body: Center(child: TextButton(
            onPressed: () => StaffBadgeDialog.show(ctx, worker), child: const Text('och'))));
      })),
    ));
    await tester.tap(find.text('och'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('badge_qr')), findsOneWidget);
    expect(find.text(worker.fullName), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('badge_renew')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yangi karta').last);
    await tester.pumpAndSettle();
    final second = (await repos.attendance.badge(worker.id)).code;
    expect(second, isNot(first));
  });

  testWidgets('Telefonda skaner maydoni ekran klaviaturasini ochmaydi', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(Provider<AppRepositories>.value(
      value: _repos(),
      child: const MaterialApp(home: Scaffold(body: ScannerKioskScreen())),
    ));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byKey(const ValueKey('scan_input')));
    expect(field.keyboardType, TextInputType.none);
    expect(find.byKey(const ValueKey('scan_camera')), findsOneWidget);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });
}
