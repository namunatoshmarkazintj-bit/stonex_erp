import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stonex_erp/data/api_client.dart';
import 'package:stonex_erp/data/api_repositories.dart';
import 'package:stonex_erp/data/local_session_store.dart';
import 'package:stonex_erp/data/local_storage_service.dart';
import 'package:stonex_erp/domain/models.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await LocalStorageService.init();
  });

  Map<String, dynamic> user() => {
        'id': 1,
        'username': 'admin',
        'full_name': 'Xo‘jayin',
        'role': 'admin',
        'is_active': true,
      };

  test('Ertasi kuni eskirgan token login so‘ramasdan yangilanadi', () async {
    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add('${req.url.path} ${req.headers['Authorization'] ?? ''}');
      if (req.url.path == '/auth/refresh') {
        final body = jsonDecode(req.body) as Map;
        if (body['refresh_token'] != 'kalit-30-kun') {
          return http.Response('{"detail":"x"}', 401);
        }
        return http.Response(
            jsonEncode({
              'access_token': 'yangi',
              'refresh_token': 'kalit-yangi',
              'user': user()
            }),
            200,
            headers: {'content-type': 'application/json'});
      }
      if (req.headers['Authorization'] == 'Bearer yangi') {
        return http.Response(jsonEncode(user()), 200,
            headers: {'content-type': 'application/json'});
      }
      return http.Response('{"detail":"Kirish talab qilinadi"}', 401);
    });

    final api = ApiClient('http://test', client: client);
    final repo = ApiAuthRepository(api);
    LocalSessionStore.saveSession(
        token: 'eskirgan', refreshToken: 'kalit-30-kun', user: AppUser.fromJson(user()));

    final restored = await repo.tryRestoreSession();
    expect(restored?.username, 'admin');
    expect(calls.where((c) => c.startsWith('/auth/refresh')).length, 1);
    final saved = LocalSessionStore.loadSession()!;
    expect(saved.token, 'yangi');
    expect(saved.refreshToken, 'kalit-yangi');
  });

  test('Kalit bekor qilingan bo‘lsa (parol almashgan) login oynasiga qaytadi',
      () async {
    final api = ApiClient('http://test',
        client: MockClient((_) async => http.Response('{"detail":"x"}', 401)));
    final repo = ApiAuthRepository(api);
    LocalSessionStore.saveSession(
        token: 'eskirgan', refreshToken: 'bekor', user: AppUser.fromJson(user()));
    expect(await repo.tryRestoreSession(), isNull);
    expect(LocalSessionStore.loadSession(), isNull);
  });

  test('Internet yo‘q bo‘lsa sessiya o‘chirilmaydi', () async {
    final api = ApiClient('http://test',
        client: MockClient((_) async => throw http.ClientException('offline')));
    final repo = ApiAuthRepository(api);
    LocalSessionStore.saveSession(
        token: 't', refreshToken: 'r', user: AppUser.fromJson(user()));
    expect((await repo.tryRestoreSession())?.username, 'admin');
    expect(LocalSessionStore.loadSession()?.refreshToken, 'r');
  });
}
