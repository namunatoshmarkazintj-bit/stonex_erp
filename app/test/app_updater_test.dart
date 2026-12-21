import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stonex_erp/core/app_version.dart';
import 'package:stonex_erp/data/app_updater.dart';

void main() {
  test('Versiya pubspec bilan bir xil', () {
    expect(AppVersion.build, greaterThan(0));
    expect(AppVersion.repo, contains('/'));
  });

  test('version.json o‘qiladi va yangisi aniqlanadi', () async {
    final client = MockClient((req) async {
      expect(req.url.toString(),
          'https://github.com/${AppVersion.repo}/releases/latest/download/version.json');
      return http.Response(
          jsonEncode({
            'build': AppVersion.build + 1,
            'version': '9.9.9',
            'tag': 'v9.9.9-b${AppVersion.build + 1}',
            'notes': 'Yangi narsalar'
          }),
          200);
    });
    final info = await AppUpdater.instance.latest(client: client);
    expect(info.isNewer, isTrue);
    expect(info.version, '9.9.9');
    expect(info.assetUrl(AppVersion.androidAsset),
        'https://github.com/${AppVersion.repo}/releases/download/v9.9.9-b${AppVersion.build + 1}/${AppVersion.androidAsset}');
  });

  test('Eski yoki bir xil versiya yangisi deb hisoblanmaydi', () {
    expect(UpdateInfo(build: AppVersion.build, version: '', tag: '').isNewer, isFalse);
    expect(UpdateInfo(build: AppVersion.build - 1, version: '', tag: '').isNewer, isFalse);
  });

  test('Nashr hali yo‘q bo‘lsa tushunarli xabar', () async {
    final client = MockClient((_) async => http.Response('Not Found', 404));
    expect(
      () => AppUpdater.instance.latest(client: client),
      throwsA(isA<UpdateException>().having((e) => e.message, 'message', contains('joylanmagan'))),
    );
  });

  test('Testda avtomatik yangilanish o‘chiq (ishga xalal bermaydi)', () {
    expect(AppUpdater.isSupported, isFalse);
  });
}
