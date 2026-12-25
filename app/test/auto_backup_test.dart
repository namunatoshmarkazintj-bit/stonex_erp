import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stonex_erp/core/config.dart';
import 'package:stonex_erp/data/auto_backup_service.dart';
import 'package:stonex_erp/data/local_storage_service.dart';
import 'package:stonex_erp/ui/backup_restore_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final good = utf8.encode(
      'DELETE FROM sales;\n-- Zaxiralash muvaffaqiyatli yakunlandi!\n-- HMAC-SHA256: ab\n');
  late Directory dir;
  late DateTime now;
  late Future<List<int>> Function() download;
  late Future<String> Function() requestToken;
  late AutoBackupService s;

  List<String> files() => dir
      .listSync()
      .map((f) => f.path.split(Platform.pathSeparator).last)
      .toList()
    ..sort();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStorageService.init();
    for (final k in ['enabled', 'folder', 'last', 'token']) {
      await LocalStorageService.remove('auto_backup_${k}_v1');
    }
    dir = Directory.systemTemp.createTempSync('kafel_zaxira');
    now = DateTime(2026, 12, 18, 14, 0);
    download = () async => good;
    requestToken = () async => 'qurilma-tokeni';
    s = AutoBackupService(
        download: () => download(),
        requestToken: () => requestToken(),
        defaultFolder: () async => dir.path,
        now: () => now);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('o‘chiq bo‘lsa avtomatik saqlanmaydi, qo‘lda saqlash ishlaydi',
      () async {
    await s.checkNow();
    expect(files(), isEmpty);
    await s.saveManually();
    await s.saveManually();
    expect(files().length, 2); // har safar yangi fayl
  });

  test('kuniga bitta fayl: shu kungi birinchi kirishda saqlanadi', () async {
    await s.userSignedIn(admin: true);
    await s.setEnabled(true);
    expect(files(), ['Kafel_2026-12-18_14-00-00_avto.sql']);
    // Shu kuni qayta kirish yoki tugmani o'chirib-yoqish ikkinchi fayl yaratmaydi
    s.userSignedOut();
    await s.userSignedIn(admin: false);
    await s.setEnabled(false);
    await s.setEnabled(true);
    expect(files().length, 1);

    // Ertasi kuni hech kim kirmaguncha saqlanmaydi, kassir kirishi bilan saqlanadi
    s.userSignedOut();
    now = DateTime(2026, 12, 19, 8, 59);
    await s.checkNow();
    expect(files().length, 1);
    now = DateTime(2026, 12, 19, 9, 5);
    await s.userSignedIn(admin: false);
    await s.checkNow();
    expect(files().last, 'Kafel_2026-12-19_09-05-00_avto.sql');
    expect(files().length, 2);

    await s.setEnabled(false);
    now = DateTime(2026, 12, 20, 9);
    await s.userSignedIn(admin: false);
    expect(files().length, 2);
  }, skip: !Platform.isWindows);

  test('xatoda chala fayl qolmaydi, 5 daqiqadan keyin qayta urinadi', () async {
    final messages = <String>[];
    s.onFailure = messages.add;
    await s.userSignedIn(admin: true);
    download = () async => utf8.encode('DELETE FROM sales;');
    await s.setEnabled(true);
    expect(files(), isEmpty);
    expect(s.lastError, isNotNull);
    download = () async => good;
    now = now.add(const Duration(minutes: 1));
    await s.checkNow();
    expect(files(), isEmpty);
    now = now.add(const Duration(minutes: 5));
    await s.checkNow();
    expect(files().length, 1);
    expect(s.lastError, isNull);
    expect(messages.length, 1);
  });

  test('token shifrlab saqlanadi, o‘chirilganda yo‘qoladi', () async {
    await s.setEnabled(true);
    expect(s.hasDeviceToken, isTrue);
    expect(LocalStorageService.getString('auto_backup_token_v1'),
        isNot(contains('qurilma-tokeni')));
    await s.setEnabled(false);
    expect(s.hasDeviceToken, isFalse);
  });

  test('server ruxsat bermasa yoqilmaydi va sababi ko‘rinadi', () async {
    requestToken = () async => throw Exception('server javob bermadi');
    await s.setEnabled(true);
    expect(s.enabled, isFalse);
    expect(s.lastError, contains('server javob bermadi'));
    expect(files(), isEmpty);
  });

  test('kassir kirganda qurilma tokeni bilan serverdan olinadi', () async {
    // flutter_test tarmoqni soxta 400 bilan almashtiradi; bu yerda mahalliy server haqiqiy
    final oldOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = oldOverrides);
    final asked = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) {
      asked.add(
          '${req.uri.path} ${req.headers.value(HttpHeaders.authorizationHeader)}');
      req.response
        ..add(good)
        ..close();
    });
    final oldUrl = AppConfig.apiBaseUrl;
    AppConfig.apiBaseUrl = 'http://127.0.0.1:${server.port}';
    addTearDown(() => AppConfig.apiBaseUrl = oldUrl);

    final real = AutoBackupService(
        requestToken: () async => 'qurilma-tokeni',
        defaultFolder: () async => dir.path,
        now: () => now);
    await real.userSignedIn(admin: false);
    await real.setEnabled(true);
    expect(asked, ['/backup/auto Bearer qurilma-tokeni']);
    expect(files().length, 1);
  });

  testWidgets('dialogda tugma ko‘rinadi va kichik ekranga sig‘adi',
      (tester) async {
    tester.view.physicalSize = const Size(1366, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: BackupRestoreDialog()));
    await tester.pump();
    expect(find.byType(Switch), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    expect(find.text('Hozir saqlash'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: !Platform.isWindows);
}
