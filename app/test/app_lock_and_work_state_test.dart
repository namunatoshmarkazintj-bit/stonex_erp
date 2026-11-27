import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stonex_erp/data/local_security_store.dart';
import 'package:stonex_erp/data/local_storage_service.dart';
import 'package:stonex_erp/data/work_state_store.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/state/app_lock_controller.dart';
import 'package:stonex_erp/ui/pin_lock_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppUser testUser;
  late Product testProduct1;
  late Product testProduct2;
  late List<CartLine> initialCart;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStorageService.init();

    testUser = const AppUser(
      id: 777,
      username: 'kassir_ali',
      fullName: 'Ali Valiyev',
      role: Role.kassir,
    );

    testProduct1 = const Product(
      id: 101,
      sku: 'KAF-120-60',
      name: 'Kafol 120x60 Oq Marvarid',
      category: 'Kafol',
      unit: 'm2',
      price: 150000,
      costPrice: 110000,
      stock: 500,
    );

    testProduct2 = const Product(
      id: 102,
      sku: 'KER-60-60',
      name: 'Kerama Granit 60x60 Kulrang',
      category: 'Kerama granit',
      unit: 'dona',
      price: 45000,
      costPrice: 32000,
      stock: 200,
    );

    initialCart = [
      CartLine(testProduct1, quantity: 15.5),
      CartLine(testProduct2, quantity: 40.0),
    ];

    // Har safar test oldidan tozalash
    WorkStateStore.clearAll(testUser.id);
  });

  group('PIN-kod va 30 daqiqalik ish holatini saqlash tizimi testlari', () {
    test('1-holat: 5 daqiqadan so‘ng qaytish - PIN so‘raladi va oldingi ish holati (savat va sahifa) to‘liq tiklanadi', () {
      final controller = AppLockController(inactiveDebounce: Duration.zero);
      controller.syncUser(testUser);
      controller.setPin('7890');

      // Foydalanuvchi Savdo (POS - index 1) sahifasida mahsulotlar tanladi
      WorkStateStore.saveState(
        userId: testUser.id,
        navIndex: 1,
        cartLines: initialCart,
        heldCarts: [],
        activeTime: DateTime.now().subtract(const Duration(minutes: 5)),
      );

      // Foydalanuvchi ilovadan chiqdi / minimallashtirdi
      controller.didChangeAppLifecycleState(AppLifecycleState.inactive);
      expect(controller.isLocked, isTrue, reason: 'Ilovadan chiqilganda darhol PIN so‘ralishi shart');

      // Ilovaga 5 daqiqadan so'ng qaytdi
      controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(controller.isLocked, isTrue, reason: 'PIN ekrani kutib olishi shart');

      // Noto'g'ri PIN kiritilganda qulf ochilmasligi kerak
      final wrongUnlock = controller.unlock('0000');
      expect(wrongUnlock, isFalse);
      expect(controller.isLocked, isTrue);

      // To'g'ri PIN kiritildi
      final unlockOk = controller.unlock('7890');
      expect(unlockOk, isTrue);
      expect(controller.isLocked, isFalse);
      expect(controller.lastUnlockWithin30Min, isTrue);

      // Ish holatini tekshirish
      final saved = WorkStateStore.getSavedState(testUser.id);
      expect(saved, isNotNull);
      expect(saved!.isWithin30Minutes, isTrue);
      expect(saved.lastNavIndex, 1);
      expect(saved.cartLines.length, 2);
      expect(saved.cartLines[0].product.name, 'Kafol 120x60 Oq Marvarid');
      expect(saved.cartLines[0].quantity, 15.5);
      expect(saved.cartLines[1].quantity, 40.0);

      controller.dispose();
    });

    test('2-holat: 20 daqiqadan so‘ng qaytish - PIN so‘raladi va ish holati to‘liq saqlanadi', () {
      final controller = AppLockController(inactiveDebounce: Duration.zero);
      controller.syncUser(testUser);
      controller.setPin('4321');

      WorkStateStore.saveState(
        userId: testUser.id,
        navIndex: 2, // Ombor sahifasi
        cartLines: initialCart,
        heldCarts: [],
        activeTime: DateTime.now().subtract(const Duration(minutes: 20)),
      );

      controller.lockNow();
      expect(controller.isLocked, isTrue);

      final unlocked = controller.unlock('4321');
      expect(unlocked, isTrue);
      expect(controller.lastUnlockWithin30Min, isTrue);

      final saved = WorkStateStore.getSavedState(testUser.id);
      expect(saved, isNotNull);
      expect(saved!.isWithin30Minutes, isTrue);
      expect(saved.lastNavIndex, 2);
      expect(saved.cartLines.length, 2);

      controller.dispose();
    });

    test('3-holat: 29 daqiqadan so‘ng qaytish - PIN so‘raladi va 30 daqiqa tugamagani uchun oldingi holat tiklanadi', () {
      final controller = AppLockController(inactiveDebounce: Duration.zero);
      controller.syncUser(testUser);
      controller.setPin('5555');

      WorkStateStore.saveState(
        userId: testUser.id,
        navIndex: 1,
        cartLines: initialCart,
        heldCarts: [],
        activeTime: DateTime.now().subtract(const Duration(minutes: 29, seconds: 30)),
      );

      controller.didChangeAppLifecycleState(AppLifecycleState.hidden);
      expect(controller.isLocked, isTrue);

      final unlocked = controller.unlock('5555');
      expect(unlocked, isTrue);
      expect(controller.lastUnlockWithin30Min, isTrue);

      final saved = WorkStateStore.getSavedState(testUser.id);
      expect(saved, isNotNull);
      expect(saved!.isWithin30Minutes, isTrue);
      expect(saved.cartLines.length, 2);

      controller.dispose();
    });

    test('4-holat: 35 daqiqadan so‘ng qaytish - PIN so‘raladi, login sessiyasi SAQLANADI, lekin vaqtinchalik holat asosiy oynaga o‘tadi', () {
      final controller = AppLockController(inactiveDebounce: Duration.zero);
      controller.syncUser(testUser);
      controller.setPin('8888');

      // Foydalanuvchi ilovadan chiqdi
      controller.didChangeAppLifecycleState(AppLifecycleState.inactive);
      expect(controller.isLocked, isTrue);

      // Oradan 35 daqiqa vaqt o'tdi:
      WorkStateStore.saveState(
        userId: testUser.id,
        navIndex: 1,
        cartLines: initialCart,
        heldCarts: [],
        activeTime: DateTime.now().subtract(const Duration(minutes: 35)),
      );

      // PIN kiritildi
      final unlocked = controller.unlock('8888');
      expect(unlocked, isTrue);
      // 30 daqiqadan oshgani sababli lastUnlockWithin30Min = false bo'lishi kerak:
      expect(controller.lastUnlockWithin30Min, isFalse);

      // Vaqtinchalik savat va navIndex 0 ga qaytgan bo'lishi kerak:
      final saved = WorkStateStore.getSavedState(testUser.id);
      expect(saved, isNotNull);
      expect(saved!.isWithin30Minutes, isFalse);
      expect(saved.lastNavIndex, 0);
      expect(saved.cartLines.isEmpty, isTrue);

      // Lekin foydalanuvchi sessiyasi tirik (logout bo'lmagan):
      expect(controller.currentUser, isNotNull);
      expect(controller.currentUser!.id, 777);

      controller.dispose();
    });

    test('5-holat: Kompyuter qayta yoqildi / Ilova yopilib qayta ochildi (30 daqiqa ichida) - PIN so‘raladi va oldingi ish holati tiklanadi', () {
      // 1-bosqich: Ilova ishlaganda ma'lumotlar saqlangan
      WorkStateStore.saveState(
        userId: testUser.id,
        navIndex: 1,
        cartLines: initialCart,
        heldCarts: [],
        activeTime: DateTime.now().subtract(const Duration(minutes: 10)),
      );
      LocalSecurityStore.savePin(userId: testUser.id, pin: '9999', enabled: true);

      // 2-bosqich: Dastur yopildi va yangi instansiya bilan qayta ochildi
      final newController = AppLockController(inactiveDebounce: Duration.zero);
      newController.syncUser(testUser);

      // Qayta ochilganda PIN so'ralishi shart:
      expect(newController.isLocked, isTrue);

      // PIN kiritildi
      final unlocked = newController.unlock('9999');
      expect(unlocked, isTrue);
      expect(newController.lastUnlockWithin30Min, isTrue);

      // 30 daqiqa tugamaganligi uchun oldingi holat saqlangan
      final saved = WorkStateStore.getSavedState(testUser.id);
      expect(saved, isNotNull);
      expect(saved!.isWithin30Minutes, isTrue);
      expect(saved.lastNavIndex, 1);
      expect(saved.cartLines.length, 2);

      newController.dispose();
    });

    test('6-holat: Foydalanuvchi Logout tugmasini bosdi - Sessiya va vaqtinchalik holat to‘liq tozalanadi', () {
      final controller = AppLockController(inactiveDebounce: Duration.zero);
      controller.syncUser(testUser);
      controller.setPin('1234');

      WorkStateStore.saveState(
        userId: testUser.id,
        navIndex: 1,
        cartLines: initialCart,
        heldCarts: [],
        activeTime: DateTime.now(),
      );

      // Foydalanuvchi tizimdan chiqdi (Logout)
      controller.onLogout();

      expect(controller.currentUser, isNull);
      expect(controller.isLocked, isFalse);

      // Barcha vaqtinchalik ish holati tozalangan bo'lishi kerak:
      final saved = WorkStateStore.getSavedState(testUser.id);
      expect(saved, isNull);

      controller.dispose();
    });

    testWidgets('Ochiq modal dialog (masalan, Yangi mahsulot qo‘shish) PIN kod ostida to‘liq himoyalanishi va 30 daqiqa ichida qaytganda 100% tiklanishi', (tester) async {
      final appLock = AppLockController(inactiveDebounce: Duration.zero);
      appLock.syncUser(testUser);
      appLock.setPin('1234');

      final textController = TextEditingController(text: 'Yangi Kafel Oq 60x60');

      await tester.pumpWidget(
        ChangeNotifierProvider<AppLockController>.value(
          value: appLock,
          child: MaterialApp(
            navigatorKey: rootNavigatorKey,
            home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showDialog(
                      context: ctx,
                      builder: (_) => AlertDialog(
                        title: const Text('Yangi mahsulot qo‘shish'),
                        content: TextField(
                          controller: textController,
                        ),
                      ),
                    );
                  },
                  child: const Text('Mahsulot qo‘shish'),
                ),
              ),
            ),
          ),
          builder: (context, child) {
            return ListenableBuilder(
              listenable: appLock,
              builder: (context, _) {
                final isLocked = appLock.isLocked;
                return Stack(
                  children: [
                    if (child != null)
                      AbsorbPointer(
                        absorbing: isLocked,
                        child: FocusScope(
                          canRequestFocus: !isLocked,
                          child: child,
                        ),
                      ),
                    if (isLocked)
                      Positioned.fill(
                        child: HeroControllerScope.none(
                          child: Navigator(
                            onGenerateRoute: (_) => MaterialPageRoute(
                              builder: (_) => PinLockScreen(user: testUser),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );

      // Foydalanuvchi "Mahsulot qo'shish" tugmasini bosdi va modal dialog ochildi:
      await tester.tap(find.text('Mahsulot qo‘shish'));
      await tester.pumpAndSettle();
      expect(find.text('Yangi mahsulot qo‘shish'), findsOneWidget);
      expect(find.text('Yangi Kafel Oq 60x60'), findsOneWidget);

      // Foydalanuvchi boshqa dasturga o'tdi (ilova fokusni yo'qotdi):
      appLock.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Endi PIN-kod ekrani ko'rinishi shart:
      expect(find.byType(PinLockScreen), findsOneWidget);

      // Foydalanuvchi 4 xonali PIN-kodni kiritdi (5 daqiqa ichida):
      final unlocked = appLock.unlock('1234');
      expect(unlocked, isTrue);
      await tester.pumpAndSettle();

      // PIN-kod ekrani yo'qoldi, va ochiq turgan "Yangi mahsulot qo'shish" oynasi
      // kiritilgan matni bilan o'z joyida saqlanib turibdi:
      expect(find.byType(PinLockScreen), findsNothing);
      expect(find.text('Yangi mahsulot qo‘shish'), findsOneWidget);
      expect(find.text('Yangi Kafel Oq 60x60'), findsOneWidget);

      textController.dispose();
      appLock.dispose();
    });
  });
}
