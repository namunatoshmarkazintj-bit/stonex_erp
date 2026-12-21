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
}
