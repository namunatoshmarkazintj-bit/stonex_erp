import 'dart:io';

Directory? _testRoot;

/// Lokal fayllar saqlanadigan asosiy papka (ichida `stonex_erp/` ochiladi).
///
/// `flutter test` paytida vaqtinchalik papka qaytadi: testlar shu kompyuterdagi
/// haqiqiy dasturning savati, sessiyasi va oflayn savdolariga tegmasligi kerak.
String appDataRoot() {
  final env = Platform.environment;
  if (env.containsKey('FLUTTER_TEST')) {
    return (_testRoot ??= Directory.systemTemp.createTempSync('stonex_test_'))
        .path;
  }
  return env['APPDATA'] ?? env['HOME'] ?? Directory.systemTemp.path;
}
