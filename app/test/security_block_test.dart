import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stonex_erp/core/brand.dart';
import 'package:stonex_erp/core/local_crypto.dart';
import 'package:stonex_erp/data/local_security_store.dart';
import 'package:stonex_erp/data/local_session_store.dart';
import 'package:stonex_erp/data/local_storage_service.dart';
import 'package:stonex_erp/data/offline_cache_store.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/data/repositories.dart';
import 'package:stonex_erp/data/work_state_store.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/state/app_lock_controller.dart';
import 'package:stonex_erp/state/auth_controller.dart';
import 'package:stonex_erp/state/cart_controller.dart';
import 'package:stonex_erp/state/currency_controller.dart';
import 'package:stonex_erp/state/theme_controller.dart';
import 'package:stonex_erp/ui/home_shell.dart';
import 'package:stonex_erp/ui/login_screen.dart';
import 'package:stonex_erp/ui/pin_lock_screen.dart';

AppRepositories _makeRepos(MockStore store) => AppRepositories(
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

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStorageService.init();
  });

  test('PIN kodlar ochiq matnda emas, shifrlangan va xesh ko‘rinishida saqlanadi', () {
    const uid = 98765;
    LocalSecurityStore.removePin(uid);
    LocalSecurityStore.savePin(userId: uid, pin: '4829', enabled: true);

    final raw = LocalStorageService.getString(Brand.securityPrefKey) ?? '';
    expect(raw, startsWith('enc\$v1\$'));
    expect(raw, isNot(contains('4829')));
    expect(raw, isNot(contains('pin_hash')));
    final unsealed = LocalCrypto.unsealText(raw) ?? '';
    expect(unsealed, isNot(contains('4829')));
    expect(unsealed, contains('pin_hash'));
    expect(unsealed, contains('s256\$'));

    expect(LocalSecurityStore.verifyPin(uid, '4829'), isTrue);
    expect(LocalSecurityStore.verifyPin(uid, '1234'), isFalse);
    expect(LocalSecurityStore.verifyPin(uid, '0000'), isFalse);

    LocalSecurityStore.removePin(uid);
  });

  test('Eski ochiq matnli PIN avtomatik xeshga va shifrga o‘tkaziladi', () {
    const uid = 98766;
    final seeded = jsonEncode({
      'pins': {
        '$uid': {'pin': '7319', 'enabled': true}
      }
    });
    LocalStorageService.setString(Brand.securityPrefKey, seeded);

    expect(LocalSecurityStore.verifyPin(uid, '7319'), isTrue);
    final migrated = LocalStorageService.getString(Brand.securityPrefKey) ?? '';
    expect(migrated, startsWith('enc\$v1\$'));
    expect(migrated, isNot(contains('7319')));
    final unsealed = LocalCrypto.unsealText(migrated) ?? '';
    expect(unsealed, isNot(contains('7319')));
    expect(unsealed, contains('pin_hash'));
    LocalSecurityStore.removePin(uid);
  });

  test('Sessiya, oflayn kesh va PIN blokirovkasi shifrlangan va buzilishdan himoyalangan', () {
    const uid = 98767;
    LocalSecurityStore.removePin(uid);
    LocalSecurityStore.savePin(userId: uid, pin: '5511', enabled: true);

    // 5 marta xato PIN -> vaqtinchalik bloklanadi va to'g'ri PIN ham qabul qilinmaydi
    for (var i = 0; i < 5; i++) {
      expect(LocalSecurityStore.verifyPin(uid, '9999'), isFalse);
    }
    expect(LocalSecurityStore.remainingLockSeconds(uid), greaterThan(0));
    expect(LocalSecurityStore.verifyPin(uid, '5511'), isFalse);
    LocalSecurityStore.removePin(uid);

    // Sessiya va oflayn kesh shifrlanishi + buzilgan shifr rad etilishi
    final sealedSample = LocalCrypto.sealText('{"secret":"jwt_123"}');
    expect(sealedSample, startsWith('enc\$v1\$'));
    expect(LocalCrypto.unsealText(sealedSample), '{"secret":"jwt_123"}');
    final tampered = '${sealedSample.substring(0, sealedSample.length - 4)}AAAA';
    expect(LocalCrypto.unsealText(tampered), isNull);

    const user = AppUser(id: uid, username: 'test_sec', fullName: 'Test Sec', role: Role.kassir, isActive: true);
    LocalSessionStore.saveSession(token: 'SECRET_ACCESS_TOKEN_XYZ', refreshToken: 'SECRET_REFRESH_ABC', user: user);
    final rawSess = LocalStorageService.getString(Brand.sessionPrefKey) ?? '';
    expect(rawSess, startsWith('enc\$v1\$'));
    expect(rawSess, isNot(contains('SECRET_ACCESS_TOKEN_XYZ')));
    expect(rawSess, isNot(contains('SECRET_REFRESH_ABC')));
    final loaded = LocalSessionStore.loadSession();
    expect(loaded?.token, 'SECRET_ACCESS_TOKEN_XYZ');
    expect(loaded?.refreshToken, 'SECRET_REFRESH_ABC');
    LocalSessionStore.clearSession();

    OfflineCacheStore.saveProducts([{'id': 1, 'name': 'Maxfiy Kafel'}]);
    final rawCache = LocalStorageService.getString('${Brand.cachePrefix}products_cache.json') ?? '';
    expect(rawCache, startsWith('enc\$v1\$'));
    expect(rawCache, isNot(contains('Maxfiy Kafel')));
    expect(OfflineCacheStore.loadProducts().first['name'], 'Maxfiy Kafel');
  });

  testWidgets('Admin xodimni bloklaganda 5 soniyaga yetmasdan ilovadan chiqarilib login so‘raladi', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final store = MockStore();
    final repos = _makeRepos(store);
    final authCtrl = AuthController(repos.auth);
    final lockCtrl = AppLockController(inactiveDebounce: Duration.zero);
    addTearDown(() {
      authCtrl.dispose();
      lockCtrl.dispose();
    });

    // Kassir hisobiga kirish
    final cashierRec = store.users['kassir']!;
    await authCtrl.login(cashierRec.user.username, cashierRec.password);
    expect(authCtrl.user, isNotNull);
    final empId = authCtrl.user!.id;
    WorkStateStore.clearAll(empId);
    addTearDown(() => WorkStateStore.clearAll(empId));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppRepositories>.value(value: repos),
          ChangeNotifierProvider<AuthController>.value(value: authCtrl),
          ChangeNotifierProvider<AppLockController>.value(value: lockCtrl),
          ChangeNotifierProvider(create: (_) => CartController(repos.sales)),
          ChangeNotifierProvider(create: (_) => CurrencyController()),
          ChangeNotifierProvider(create: (_) => ThemeController()),
        ],
        child: MaterialApp(
          navigatorKey: rootNavigatorKey,
          home: Consumer<AuthController>(
            builder: (_, auth, __) => auth.user == null
                ? const LoginScreen()
                : HomeShell(user: auth.user!),
          ),
          builder: (_, child) => Consumer2<AuthController, AppLockController>(
            builder: (_, auth, lock, __) {
              if (lock.currentUser?.id != auth.user?.id) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  lock.syncUser(auth.user);
                });
              }
              final isLocked = auth.user != null && lock.isLocked;
              return Stack(
                children: [
                  if (child != null) child,
                  if (isLocked) PinLockScreen(user: auth.user!),
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    // Hatto PIN qulf ekrani ochiq bo'lganida ham bloklash tekshiruvi ishlaydi
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.byType(PinLockScreen), findsOneWidget);

    // Admin xodimni bloklaydi (isActive = false)
    await repos.users.update(empId, isActive: false);

    // 4 soniya ichida (< 5s!) HomeShell va PinLockScreen yopilib LoginScreen chiqishi shart
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();

    expect(authCtrl.user, isNull);
    expect(find.byType(HomeShell), findsNothing);
    expect(find.byType(PinLockScreen), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.textContaining('bloklangan'), findsOneWidget);

    // Xodim endi eski hisob bilan qayta kira olmaydi
    await authCtrl.login(cashierRec.user.username, cashierRec.password);
    expect(authCtrl.user, isNull);
  });
}
