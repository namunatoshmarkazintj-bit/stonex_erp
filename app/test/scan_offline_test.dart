import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stonex_erp/core/entry_qr.dart';
import 'package:stonex_erp/data/api_client.dart' show ApiException;
import 'package:stonex_erp/data/local_storage_service.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/data/scan_queue_store.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/ui/scanner_kiosk_screen.dart';

/// Internet o'chib-yoqiladigan sinov ombori
class _FlakyAttendance extends MockAttendanceRepository {
  _FlakyAttendance(super.store);
  bool online = false;
  final sent = <DateTime?>[];

  @override
  Future<ScanResult> scan(String code, {String? device, DateTime? scannedAt}) async {
    if (!online) throw ApiException('Serverga ulanib bo‘lmadi.');
    sent.add(scannedAt);
    return super.scan(code, device: device, scannedAt: scannedAt);
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStorageService.init();
  });

  test('Telefon kodi server hisoblagani bilan aynan bir xil (HMAC-SHA256)', () {
    // Python: hmac.new(b"abc123", b"7:119618880:15", sha256).hexdigest()[:24] — har 15 soniyada
    final at = DateTime.utc(2026, 11, 10, 4, 0, 10);
    expect(EntryQr.step, 15);
    expect(EntryQr.stepOf(at), 119618880);
    expect(EntryQr.code(userId: 7, key: 'abc123', at: at), 'NKX4-7-119618880-ecd6825bf012632d29b0edb3');
    expect(EntryQr.secondsLeft(at), 5);
    // 15 soniyadan keyin kod almashadi
    expect(EntryQr.code(userId: 7, key: 'abc123', at: at.add(const Duration(seconds: 5))),
        isNot(EntryQr.code(userId: 7, key: 'abc123', at: at)));
  });

  test('Telefon kaliti shifrlangan holda saqlanadi', () async {
    await EntryQr.saveKey(5, 'maxfiy-kalit');
    expect(EntryQr.cachedKey(5), 'maxfiy-kalit');
    final raw = LocalStorageService.getString('entry_qr_key_v1_5')!;
    expect(raw.contains('maxfiy-kalit'), isFalse);
  });

  testWidgets('Internet yo‘q: skan asl vaqti bilan saqlanadi, internet kelganda yuboriladi', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = MockStore();
    final att = _FlakyAttendance(store);
    final repos = AppRepositories(
      auth: MockAuthRepository(store), products: MockProductRepository(store),
      sales: MockSalesRepository(store), finance: MockFinanceRepository(store),
      production: MockProductionRepository(store), users: MockUserRepository(store),
      stock: MockStockRepository(store), notifications: MockNotificationRepository(store),
      customers: MockCustomerRepository(store), attendance: att,
      deliveries: MockDeliveryRepository(store),
    );
    final worker = (await repos.users.list()).firstWhere((u) => u.role == Role.ishchi);
    final code = (await att.badge(worker.id)).code;

    await tester.pumpWidget(Provider<AppRepositories>.value(
      value: repos,
      child: const MaterialApp(home: Scaffold(body: ScannerKioskScreen())),
    ));
    await tester.pumpAndSettle();

    final before = DateTime.now();
    await tester.enterText(find.byKey(const ValueKey('scan_input')), code);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Skan saqlandi (internet yo‘q)'), findsOneWidget);
    expect(find.text('1 ta skan internet kutmoqda'), findsOneWidget);
    expect(ScanQueueStore.load().single.code, code);

    // Ilova yopilib ochilsa ham navbat saqlanadi
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(Provider<AppRepositories>.value(
      value: repos,
      child: const MaterialApp(home: Scaffold(body: ScannerKioskScreen())),
    ));
    await tester.pumpAndSettle();
    expect(find.text('1 ta skan internet kutmoqda'), findsOneWidget);

    // Internet keldi: 20 soniyada navbat asl vaqti bilan yuboriladi
    att.online = true;
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('scan_pending')), findsNothing);
    expect(ScanQueueStore.load(), isEmpty);
    expect(att.sent, hasLength(1));
    expect(att.sent.single!.difference(before).inSeconds.abs() < 5, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}
