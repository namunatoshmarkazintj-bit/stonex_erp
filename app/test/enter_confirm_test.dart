import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stonex_erp/core/enter_confirm.dart';

Widget _app(Widget Function(BuildContext) page) => MaterialApp(
      home: Builder(builder: (ctx) => Scaffold(body: page(ctx))),
    );

void main() {
  setUp(() => HardwareKeyboard.instance.addHandler(enterConfirmHandler));
  tearDown(() => HardwareKeyboard.instance.removeHandler(enterConfirmHandler));

  testWidgets('Oynada maydon tanlangan: Enter — «Saqlash»', (tester) async {
    var saved = 0, cancelled = 0;
    await tester.pumpWidget(_app((ctx) => TextButton(
        onPressed: () => showDialog(
            context: ctx,
            builder: (_) => AlertDialog(
                  content: const TextField(key: ValueKey('f'), autofocus: true),
                  actions: [
                    TextButton(onPressed: () => cancelled++, child: const Text('Bekor')),
                    FilledButton(onPressed: () => saved++, child: const Text('Saqlash')),
                  ],
                )),
        child: const Text('och'))));
    await tester.tap(find.text('och'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('f')), '12');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect((saved, cancelled), (1, 0));
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    await tester.pump();
    expect(saved, 2);
  });

  testWidgets('Ko‘p qatorli izoh: Enter tugmani bosmaydi', (tester) async {
    var saved = 0;
    await tester.pumpWidget(_app((ctx) => TextButton(
        onPressed: () => showDialog(
            context: ctx,
            builder: (_) => AlertDialog(
                  content: const TextField(autofocus: true, maxLines: 4),
                  actions: [FilledButton(onPressed: () => saved++, child: const Text('Saqlash'))],
                )),
        child: const Text('och'))));
    await tester.tap(find.text('och'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(saved, 0);
  });

  testWidgets('Tab bilan «Bekor» tanlangan: Enter — «Bekor»', (tester) async {
    var saved = 0, cancelled = 0;
    await tester.pumpWidget(_app((ctx) => TextButton(
        onPressed: () => showDialog(
            context: ctx,
            builder: (_) => AlertDialog(
                  content: const Text('O‘chirilsinmi?'),
                  actions: [
                    TextButton(
                        autofocus: true, onPressed: () => cancelled++, child: const Text('Bekor')),
                    FilledButton(onPressed: () => saved++, child: const Text('O‘chirish')),
                  ],
                )),
        child: const Text('och'))));
    await tester.tap(find.text('och'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect((saved, cancelled), (0, 1));
  });

  testWidgets('Faqat oddiy tugmalar [Yo‘q][Ha]: Enter — «Ha»', (tester) async {
    var yes = 0, no = 0;
    await tester.pumpWidget(_app((ctx) => TextButton(
        onPressed: () => showDialog(
            context: ctx,
            builder: (_) => AlertDialog(
                  content: const Text('Davom etasizmi?'),
                  actions: [
                    TextButton(onPressed: () => no++, child: const Text('Yo‘q')),
                    TextButton(onPressed: () => yes++, child: const Text('Ha')),
                  ],
                )),
        child: const Text('och'))));
    await tester.tap(find.text('och'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect((yes, no), (1, 0));
  });

  testWidgets('Oyna yo‘q: Enter hech narsa bosmaydi; maydonning o‘z vazifasi buzilmaydi', (tester) async {
    var pressed = 0;
    String? submitted;
    await tester.pumpWidget(_app((ctx) => Column(children: [
          TextField(key: const ValueKey('scan'), autofocus: true, onSubmitted: (v) => submitted = v),
          FilledButton(onPressed: () => pressed++, child: const Text('Saqlash')),
        ])));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('scan')), 'NKX1-abc');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(pressed, 0);
    expect(submitted, 'NKX1-abc');
  });

  testWidgets('Oynadagi o‘chiq (disabled) asosiy tugma bosilmaydi', (tester) async {
    var other = 0;
    await tester.pumpWidget(_app((ctx) => TextButton(
        onPressed: () => showDialog(
            context: ctx,
            builder: (_) => AlertDialog(
                  content: const TextField(autofocus: true),
                  actions: [
                    TextButton(onPressed: () => other++, child: const Text('Bekor')),
                    const FilledButton(onPressed: null, child: Text('Saqlash')),
                  ],
                )),
        child: const Text('och'))));
    await tester.tap(find.text('och'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(other, 0); // «Bekor» ham bosilmaydi
  });
}
