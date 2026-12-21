import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stonex_erp/ui/namuna_ai_panel.dart';

void main() {
  testWidgets('AI paneli: statistika, o‘rganishni tasdiqlash va sozlama saqlanadi',
      (tester) async {
    final calls = <String>[];
    var style = 'normal';
    final learning = <Map<String, dynamic>>[
      {
        'id': 3,
        'phrase': 'ahvollar qalay',
        'meaning': 'Bugungi tushum',
        'status': 'pending',
        'source': 'auto',
      }
    ];
    Future<dynamic> load(String method, String path, {Object? body}) async {
      calls.add('$method $path${body == null ? '' : ' $body'}');
      if (path == '/ai/panel') {
        return {
          'period_days': 30,
          'activity': {
            'questions': 12,
            'understood': 10,
            'not_understood': 2,
            'understood_pct': 83.3
          },
          'ratings': {'good': 4, 'wrong': 1, 'unrated': 7},
          'speed': {'avg_ms': 35, 'p95_ms': 80},
          'tools': [
            {'tool': 'get_sales', 'count': 5}
          ],
          'actions': {
            'by_status': {'executed': 2},
            'recent': [
              {'id': 1, 'summary': 'Savdo', 'status': 'executed'}
            ]
          },
          'errors': {'count': 0, 'recent': []},
          'knowledge': {
            'generated_at': '2026-12-21',
            'stats': {'api': 130, 'tables': 25},
            'modules': 17,
            'known_issues': 4
          },
          'learning': {'pending': 1, 'approved': 0},
          'tokens': {'used': 0, 'note': 'tashqi model yo‘q'},
        };
      }
      if (path == '/ai/settings') {
        if (method == 'PUT') style = (body as Map)['answer_style'] as String;
        return {
          'answer_style': style,
          'alerts_enabled': true,
          'alerts_global': true
        };
      }
      if (path == '/ai/learning') return learning;
      if (path.endsWith('/approve')) {
        learning[0] = {...learning[0], 'status': 'approved'};
        return learning[0];
      }
      return {};
    }

    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: NamunaAiPanelDialog(load: load))));
    await tester.pumpAndSettle();

    expect(find.text('12'), findsOneWidget); // savollar
    expect(find.text('35 ms'), findsOneWidget);
    expect(find.text('get_sales'), findsOneWidget);

    await tester.tap(find.widgetWithText(Tab, 'O‘rganish'));
    await tester.pumpAndSettle();
    expect(find.text('«ahvollar qalay»'), findsOneWidget);
    await tester.tap(find.text('Tasdiqlash'));
    await tester.pumpAndSettle();
    expect(calls, contains('POST /ai/learning/3/approve'));
    expect(find.text('tasdiqlangan'), findsOneWidget);

    await tester.tap(find.widgetWithText(Tab, 'Sozlamalar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Qisqa'));
    await tester.pumpAndSettle();
    expect(calls, contains('PUT /ai/settings {answer_style: short}'));
  });
}
