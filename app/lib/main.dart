import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'core/enter_confirm.dart';
import 'core/theme.dart';
import 'data/auto_backup_service.dart';
import 'data/local_company_store.dart';
import 'data/local_storage_service.dart';
import 'data/repositories.dart';
import 'data/repository_factory.dart';
import 'state/app_lock_controller.dart';
import 'state/auth_controller.dart';
import 'state/cart_controller.dart';
import 'state/currency_controller.dart';
import 'state/theme_controller.dart';
import 'data/app_updater.dart';
import 'ui/auth_palette.dart';
import 'ui/home_shell.dart';
import 'ui/login_screen.dart';
import 'ui/pin_lock_screen.dart';
import 'ui/studio/studio_shell.dart';
import 'core/brand.dart';

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Enter — ochiq oynadagi asosiy tugma («Saqlash», «Tasdiqlash», «OK»)
  HardwareKeyboard.instance.addHandler(enterConfirmHandler);
  await LocalStorageService.init();
  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.manual,
    overlays: [SystemUiOverlay.top, SystemUiOverlay.bottom],
  );
  _syncCompanyInfo();
  final repos = buildRepositories();
  // AI Reklama Studio alohida oynada (--studio) faqat studiyasi bor brendda
  final studioOnly = Brand.studioEnabled && args.contains('--studio');
  AppUpdater.launchArgs = args;
  AuthPalette.studio = studioOnly;
  runApp(NamunaApp(repos: repos, studioOnly: studioOnly));
  AutoBackupService.instance.start();
}

Future<void> _syncCompanyInfo() async {
  try {
    final res = await appApiClient.get('/settings/company');
    if (res is Map<String, dynamic>) {
      final name = res['name'] as String?;
      final addr = res['address'] as String?;
      final phones = res['phones'] as List?;
      if (name != null && addr != null && phones != null) {
        LocalCompanyStore.save(
          name: name,
          address: addr,
          phones: phones.map((p) => p.toString()).toList(),
        );
      }
    }
  } catch (_) {}
}

class NamunaApp extends StatelessWidget {
  const NamunaApp({super.key, required this.repos, this.studioOnly = false});
  final AppRepositories repos;
  final bool studioOnly;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<AppRepositories>.value(value: repos),
        ChangeNotifierProvider(create: (_) => AuthController(repos.auth)),
        ChangeNotifierProvider(create: (_) => AppLockController()),
        ChangeNotifierProvider(create: (_) => CartController(repos.sales)),
        ChangeNotifierProvider(create: (_) => CurrencyController()),
        ChangeNotifierProvider(create: (_) => ThemeController()),
      ],
      child: Consumer<ThemeController>(
        builder: (_, themeCtrl, __) {
          final isDark = themeCtrl.isDark;
          final overlayStyle = SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
            systemNavigationBarColor:
                isDark ? const Color(0xFF0D1015) : Colors.white,
            systemNavigationBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarDividerColor: Colors.transparent,
          );
          SystemChrome.setSystemUIOverlayStyle(overlayStyle);

          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: overlayStyle,
            child: MaterialApp(
              title: Brand.appTitle,
              debugShowCheckedModeBanner: false,
              navigatorKey: rootNavigatorKey,
              theme: buildTheme(Brightness.light),
              darkTheme: buildTheme(Brightness.dark),
              themeMode: themeCtrl.mode,
              home: Consumer<AuthController>(
                builder: (ctx, auth, _) {
                  if (auth.loading && auth.user == null) {
                    return Scaffold(
                      backgroundColor: AuthPalette.studio
                          ? AuthPalette.background
                          : AppColors.panel,
                      body: Center(
                        child: CircularProgressIndicator(
                            color: AuthPalette.accent),
                      ),
                    );
                  }
                  if (auth.user == null) {
                    return const LoginScreen();
                  }

                  if (studioOnly) {
                    return Scaffold(
                      backgroundColor:
                          Theme.of(ctx).scaffoldBackgroundColor,
                      body: const SafeArea(child: AiReklamaStudioScreen()),
                    );
                  }

                  return HomeShell(user: auth.user!);
                },
              ),
              builder: (context, child) {
                return Consumer2<AuthController, AppLockController>(
                  builder: (ctx, auth, appLock, _) {
                    if (appLock.currentUser?.id != auth.user?.id) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        appLock.syncUser(auth.user);
                      });
                    }

                    final isLocked = auth.user != null && appLock.isLocked;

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
                                  builder: (_) =>
                                      PinLockScreen(user: auth.user!),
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
          );
        },
      ),
    );
  }
}
