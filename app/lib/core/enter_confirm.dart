import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Enter tugmasi — ochiq oynadagi asosiy tugmani bosadi ("Saqlash", "Tasdiqlash", "OK" ...).
///
/// Qoidalar (butun ilova uchun bitta joyda):
///  * Ko'p qatorli matn maydonida Enter — yangi qator (tugma bosilmaydi).
///  * O'z vazifasi bor maydon (onSubmitted: skaner, qidiruv) — o'sha ishlaydi.
///  * Klaviatura bilan tanlangan tugma bo'lsa (masalan, Tab bilan «Bekor») — o'sha bosiladi.
///  * Aks holda: ochiq oynadagi oxirgi faol FilledButton/ElevatedButton; ular bo'lmasa —
///    «Bekor/Yo'q/Yopish» dan boshqa oxirgi tugma.
///  * Oyna ochiq bo'lmasa — hech narsa qilinmaydi (oddiy sahifalarga ta'sir qilmaydi).
///
/// Klaviatura darajasidagi tinglovchi: matn maydoni Enter'ni o'zida to'xtatadi (IME ga yuboradi),
/// shuning uchun Shortcuts emas, HardwareKeyboard ishlatiladi. Faqat ochiq oynada ishlaydi.
/// main() da bir marta: HardwareKeyboard.instance.addHandler(enterConfirmHandler)
bool enterConfirmHandler(KeyEvent event) {
  if (event is! KeyDownEvent) return false;
  if (event.logicalKey != LogicalKeyboardKey.enter &&
      event.logicalKey != LogicalKeyboardKey.numpadEnter) {
    return false;
  }
  if (HardwareKeyboard.instance.isShiftPressed ||
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isAltPressed) {
    return false;
  }
  final action = _resolve();
  if (action == null) return false;
  // Kadr tugagach bosiladi (klaviatura hodisasi ichida oynani yopmaslik uchun)
  WidgetsBinding.instance.addPostFrameCallback((_) => action());
  WidgetsBinding.instance.scheduleFrame();
  return true; // Enter maydonga "bajarildi" sifatida ikkinchi marta bormaydi
}

const _cancelWords = ['bekor', 'yo‘q', "yo'q", 'yoq', 'yopish', 'orqaga', 'cancel', 'no'];

VoidCallback? _resolve() {
  final node = FocusManager.instance.primaryFocus;
  final ctx = node?.context;
  if (ctx == null || !ctx.mounted) return null;

  final editable = ctx.findAncestorWidgetOfExactType<EditableText>();
  if (editable != null) {
    if (editable.maxLines != 1) return null; // izoh maydoni: Enter — yangi qator
    if (editable.onSubmitted != null) return null; // skaner/qidiruv o'zi ishlaydi
  } else {
    // Tugma (yoki menyu bandi) tanlangan: Flutter'ning o'zi Enter bilan aynan o'shani bosadi
    final activate = Actions.maybeFind<ActivateIntent>(ctx);
    if (activate != null && activate.isEnabled(const ActivateIntent())) return null;
  }
  return _dialogPrimary(ctx);
}

Element? _findDialog(BuildContext ctx) {
  Element? found;
  ctx.visitAncestorElements((e) {
    if (e.widget is Dialog) {
      found = e;
      return false;
    }
    return true;
  });
  if (found != null) return found;
  // Fokus oynaning o'zida (maydon tanlanmagan): faqat oyna/popup marshrutida pastdan qidiramiz
  final route = ModalRoute.of(ctx);
  if (route is! PopupRoute) return null;
  void walk(Element e) {
    if (found != null) return;
    if (e.widget is Dialog) {
      found = e;
      return;
    }
    e.visitChildElements(walk);
  }

  (ctx as Element).visitChildElements(walk);
  return found;
}

String _label(Element button) {
  final buf = StringBuffer();
  void walk(Element e) {
    final w = e.widget;
    if (w is Text) buf.write(' ${w.data ?? w.textSpan?.toPlainText() ?? ''}');
    e.visitChildElements(walk);
  }

  button.visitChildElements(walk);
  return buf.toString().trim().toLowerCase();
}

VoidCallback? _dialogPrimary(BuildContext ctx) {
  final dialog = _findDialog(ctx);
  if (dialog == null) return null;
  final primary = <ButtonStyleButton>[];
  final others = <Element>[];
  void walk(Element e) {
    final w = e.widget;
    if (w is ButtonStyleButton && w.enabled) {
      if (w is FilledButton || w is ElevatedButton) {
        primary.add(w);
      } else {
        others.add(e);
      }
    }
    e.visitChildElements(walk);
  }

  dialog.visitChildElements(walk);
  if (primary.isNotEmpty) return primary.last.onPressed;
  for (final e in others.reversed) {
    final text = _label(e);
    if (text.isEmpty || _cancelWords.any((c) => text == c || text.startsWith('$c '))) continue;
    return (e.widget as ButtonStyleButton).onPressed;
  }
  return null;
}
