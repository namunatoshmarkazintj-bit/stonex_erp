import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stonex_erp/ui/namuna_ai_screen.dart';

void main() {
  testWidgets('Savolga javob chiqadi, buyruq oynani ochadi, oldingi savol uzatiladi',
      (tester) async {
    final asked = <List<String?>>[];
    final opened = <String>[];
    Future<Map<String, dynamic>> ask(String q, String? prev) async {
      asked.add([q, prev]);
      final nav = q.contains('och');
      return {
        'answer': nav ? '«Ombor» oynasini ochyapman.' : 'Savdo 5 000 so‘m',
        'rows': nav
            ? []
            : [
                {'label': 'Cheklar soni', 'value': '2 ta', 'note': null}
              ],
        'section': nav ? 'stock' : 'sales',
        'section_label': nav ? 'Ombor' : 'Savdolar',
        'navigate': nav,
        'understood': true,
        'suggestions': <String>[],
        if (!nav) 'log_id': 7,
      };
    }

    tester.view.physicalSize = const Size(380, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: NamunaAiScreen(
                userId: 1,
                ask: ask,
                onOpen: (s) {
                  opened.add(s);
                  return true;
                }))));

    await tester.tap(find.text('Bugungi savdo qancha?'));
    await tester.pumpAndSettle();
    expect(find.text('Savdo 5 000 so‘m'), findsOneWidget);
    expect(find.text('2 ta'), findsOneWidget);
    expect(find.text('Javob noto‘g‘ri'), findsOneWidget);
    expect(find.byTooltip('Savollar tarixi'), findsOneWidget);
    expect(opened, isEmpty);

    await tester.tap(find.text('Savdolar oynasini ochish'));
    expect(opened, ['sales']);

    await tester.enterText(find.byType(TextField), 'kechachi?');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(asked.last, ['kechachi?', 'Bugungi savdo qancha?']);

    await tester.enterText(find.byType(TextField), 'omborni och');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(opened, ['sales', 'stock']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Amal rejasi: tasdiqlash natijani ko‘rsatadi, xato yashirilmaydi',
      (tester) async {
    final resolved = <List<Object>>[];
    var nextId = 1;
    Future<Map<String, dynamic>> ask(String q, String? prev) async => {
          'answer': 'Savdo tayyor. Tasdiqlang.',
          'rows': [
            {'label': 'Chek summasi', 'value': '200 000 so‘m', 'note': null}
          ],
          'section': null,
          'navigate': false,
          'understood': true,
          'suggestions': <String>[],
          'tool': 'create_sale',
          'action': {'id': nextId++, 'kind': 'write', 'status': 'pending'},
        };
    Future<Map<String, dynamic>> resolve(int id, bool confirm) async {
      resolved.add([id, confirm]);
      return id == 1
          ? {'status': 'executed', 'message': 'Bajarildi: chek #9 yaratildi.'}
          : {'status': 'failed', 'message': 'Bajarilmadi: omborda yetarli emas'};
    }

    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: NamunaAiScreen(
                userId: 77,
                ask: ask,
                resolveAction: resolve,
                onOpen: (_) => true))));

    await tester.enterText(find.byType(TextField), 'Krea dan 2 kv sot');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(find.text('Tasdiqlash'), findsOneWidget);
    await tester.tap(find.text('Tasdiqlash'));
    await tester.pumpAndSettle();
    expect(resolved, [
      [1, true]
    ]);
    expect(find.text('Bajarildi: chek #9 yaratildi.'), findsOneWidget);
    expect(find.text('Holati: Bajarildi'), findsOneWidget);
    expect(find.text('Tasdiqlash'), findsNothing);

    await tester.enterText(find.byType(TextField), 'yana sot');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tasdiqlash'));
    await tester.pumpAndSettle();
    expect(find.text('Bajarilmadi: omborda yetarli emas'), findsOneWidget);
    expect(find.text('Holati: Bajarilmadi'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
