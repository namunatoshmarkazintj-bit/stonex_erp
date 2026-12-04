import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import '../data/api_client.dart';
import '../data/repository_factory.dart';

/// AI yordamchi (Claude): kompaniya ma'lumotlari bo'yicha savol-javob va hisobotlar.
/// Server faqat o'qiydi — bu ekrandan hech qanday ma'lumot o'zgartirilmaydi.
class AiAssistantScreen extends StatefulWidget {
  const AiAssistantScreen({super.key});

  @override
  State<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _ChatMsg {
  final String role; // user | assistant | error
  final String text;
  const _ChatMsg(this.role, this.text);
}

class _AiAssistantScreenState extends State<AiAssistantScreen> {
  // Ekranlar almashganda suhbat yo'qolmasligi uchun statik saqlanadi (sessiya davomida)
  static final List<_ChatMsg> _messages = [];

  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  bool _sending = false;

  static const _suggestions = [
    'Shu oyning moliyaviy hisobotini ber',
    'Qaysi mahsulotlar omborda kam qoldi?',
    'Eng ko‘p qarzdor 10 ta mijoz',
    'Bu oy eng ko‘p foyda keltirgan mahsulotlar',
    'Oxirgi 6 oy savdo dinamikasi va tahlili',
    'Kassirlar bo‘yicha bu haftagi savdolar',
  ];

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _input.text).trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _messages.add(_ChatMsg('user', text));
      _sending = true;
      _input.clear();
    });
    _scrollToEnd();

    final history = _messages
        .where((m) => m.role != 'error')
        .map((m) => {'role': m.role, 'content': m.text})
        .toList();
    try {
      final res = await appApiClient.post('/ai/chat',
          body: {'messages': history}, timeout: const Duration(minutes: 4));
      final answer = (res is Map ? res['answer'] : null)?.toString() ?? 'Javob olinmadi.';
      if (!mounted) return;
      setState(() => _messages.add(_ChatMsg('assistant', answer)));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _messages.add(_ChatMsg('error', e.message)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _messages.add(_ChatMsg('error', 'Xatolik: $e')));
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _focus.requestFocus();
      }
      _scrollToEnd();
    }
  }

  void _clear() => setState(() => _messages.clear());

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.panel,
      child: Column(
        children: [
          _header(),
          Expanded(
            child: _messages.isEmpty
                ? _emptyState()
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    itemCount: _messages.length + (_sending ? 1 : 0),
                    itemBuilder: (_, i) {
                      if (i == _messages.length) return const _TypingBubble();
                      return _Bubble(msg: _messages[i]);
                    },
                  ),
          ),
          _inputBar(),
        ],
      ),
    );
  }

  Widget _header() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(bottom: BorderSide(color: AppColors.border)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                  color: AppColors.neonLime, borderRadius: BorderRadius.circular(10)),
              child: const Icon(Icons.auto_awesome_rounded, color: AppColors.ink, size: 20),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('AI yordamchi',
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AppColors.ink)),
                  Text('Savdo, ombor, qarzlar va moliya bo‘yicha savol bering',
                      style: TextStyle(fontSize: 12, color: AppColors.muted)),
                ],
              ),
            ),
            if (_messages.isNotEmpty)
              TextButton.icon(
                onPressed: _sending ? null : _clear,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Yangi suhbat'),
              ),
          ],
        ),
      );

  Widget _emptyState() => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.insights_rounded, size: 56, color: AppColors.muted),
                const SizedBox(height: 12),
                const Text('Kompaniya ma’lumotlari bo‘yicha nima bilmoqchisiz?',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.ink)),
                const SizedBox(height: 6),
                const Text(
                  'AI faqat ma’lumotlarni o‘qiydi va tahlil qiladi, hech narsani o‘zgartirmaydi.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: AppColors.muted),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final s in _suggestions)
                      ActionChip(
                        label: Text(s),
                        backgroundColor: Colors.white,
                        side: const BorderSide(color: AppColors.border),
                        onPressed: () => _send(s),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );

  Widget _inputBar() => Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.enter): () => _send(),
                },
                child: TextField(
                  controller: _input,
                  focusNode: _focus,
                  enabled: !_sending,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: 4000,
                  textInputAction: TextInputAction.newline,
                  decoration: InputDecoration(
                    hintText: 'Masalan: kerama granit 500 kodli 2-sort mahsulot tarixi',
                    counterText: '',
                    filled: true,
                    fillColor: AppColors.panel,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 48,
              child: FilledButton(
                onPressed: _sending ? null : () => _send(),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.ink,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Icon(Icons.send_rounded, color: AppColors.neonLime),
              ),
            ),
          ],
        ),
      );
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.msg});
  final _ChatMsg msg;

  @override
  Widget build(BuildContext context) {
    final isUser = msg.role == 'user';
    final isError = msg.role == 'error';
    final bg = isUser
        ? AppColors.ink
        : isError
            ? AppColors.dangerSoft
            : Colors.white;
    final fg = isUser ? Colors.white : (isError ? AppColors.danger : AppColors.ink);

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: isUser ? 560 : 900),
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: isUser ? null : Border.all(color: isError ? AppColors.danger : AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isUser || isError)
                SelectableText(msg.text, style: TextStyle(color: fg, fontSize: 14, height: 1.4))
              else
                _MarkdownLite(msg.text),
              if (msg.role == 'assistant')
                Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    tooltip: 'Nusxa olish',
                    visualDensity: VisualDensity.compact,
                    iconSize: 16,
                    icon: const Icon(Icons.copy_rounded, color: AppColors.muted),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: msg.text));
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Nusxa olindi'), duration: Duration(seconds: 1)));
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TypingBubble extends StatelessWidget {
  const _TypingBubble();

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 10),
              Text('Ma’lumotlar tahlil qilinmoqda...',
                  style: TextStyle(color: AppColors.muted, fontSize: 13)),
            ],
          ),
        ),
      );
}

/// Oddiy markdown ko'rsatkich: sarlavhalar, ro'yxatlar, **qalin** matn va jadvallar.
class _MarkdownLite extends StatelessWidget {
  const _MarkdownLite(this.text);
  final String text;

  static const _base = TextStyle(color: AppColors.ink, fontSize: 14, height: 1.45);

  List<TextSpan> _inline(String s, TextStyle style) {
    final spans = <TextSpan>[];
    final re = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`|_\((.+?)\)_');
    var last = 0;
    for (final m in re.allMatches(s)) {
      if (m.start > last) spans.add(TextSpan(text: s.substring(last, m.start), style: style));
      if (m.group(1) != null) {
        spans.add(TextSpan(text: m.group(1), style: style.copyWith(fontWeight: FontWeight.w800)));
      } else if (m.group(2) != null) {
        spans.add(TextSpan(
            text: m.group(2),
            style: style.copyWith(fontFamily: 'monospace', backgroundColor: AppColors.panel)));
      } else {
        spans.add(TextSpan(
            text: '(${m.group(3)})', style: style.copyWith(fontStyle: FontStyle.italic, color: AppColors.muted)));
      }
      last = m.end;
    }
    if (last < s.length) spans.add(TextSpan(text: s.substring(last), style: style));
    return spans;
  }

  Widget _table(List<String> rows) {
    List<String> cells(String r) {
      var t = r.trim();
      if (t.startsWith('|')) t = t.substring(1);
      if (t.endsWith('|')) t = t.substring(0, t.length - 1);
      return t.split('|').map((c) => c.trim()).toList();
    }

    final data = rows.where((r) => !RegExp(r'^\s*\|?\s*:?-{2,}').hasMatch(r)).map(cells).toList();
    if (data.isEmpty) return const SizedBox.shrink();
    final cols = data.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(color: AppColors.border),
          children: [
            for (var i = 0; i < data.length; i++)
              TableRow(
                decoration: BoxDecoration(color: i == 0 ? AppColors.panel : Colors.white),
                children: [
                  for (var c = 0; c < cols; c++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Text.rich(TextSpan(
                          children: _inline(c < data[i].length ? data[i][c] : '',
                              i == 0 ? _base.copyWith(fontWeight: FontWeight.w800, fontSize: 13) : _base.copyWith(fontSize: 13)))),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lines = text.split('\n');
    final widgets = <Widget>[];
    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final t = line.trim();
      if (t.startsWith('|')) {
        final rows = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('|')) {
          rows.add(lines[i]);
          i++;
        }
        widgets.add(_table(rows));
        continue;
      }
      if (t.isEmpty) {
        widgets.add(const SizedBox(height: 6));
      } else if (RegExp(r'^#{1,6}\s').hasMatch(t)) {
        final level = t.indexOf(' ');
        final size = level <= 1 ? 18.0 : (level == 2 ? 16.0 : 15.0);
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 2),
          child: Text.rich(TextSpan(
              children: _inline(t.substring(level + 1), _base.copyWith(fontSize: size, fontWeight: FontWeight.w800)))),
        ));
      } else if (RegExp(r'^([-*•]|\d+\.)\s').hasMatch(t)) {
        final m = RegExp(r'^([-*•]|\d+\.)\s').firstMatch(t)!;
        final marker = m.group(1)!.endsWith('.') ? m.group(1)! : '•';
        final indent = (line.length - line.trimLeft().length) >= 2 ? 16.0 : 0.0;
        widgets.add(Padding(
          padding: EdgeInsets.only(left: indent, bottom: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 20, child: Text(marker, style: _base)),
              Expanded(child: Text.rich(TextSpan(children: _inline(t.substring(m.end), _base)))),
            ],
          ),
        ));
      } else if (RegExp(r'^-{3,}$').hasMatch(t)) {
        widgets.add(const Divider(height: 16, color: AppColors.border));
      } else {
        widgets.add(Text.rich(TextSpan(children: _inline(t, _base))));
      }
      i++;
    }
    return SelectionArea(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: widgets),
    );
  }
}
