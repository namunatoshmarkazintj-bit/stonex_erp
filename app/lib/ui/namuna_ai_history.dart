import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../data/api_client.dart';
import '../data/repository_factory.dart';

/// «Javob noto'g'ri»: izoh bilan belgilash. Muvaffaqiyatli bo'lsa true.
Future<bool> markAiAnswerWrong(BuildContext context, int logId) async {
  final ctrl = TextEditingController();
  final correct = TextEditingController();
  final comment = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Javob noto‘g‘rimi?'),
      content: SizedBox(
        width: 400,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: ctrl,
            autofocus: true,
            maxLines: 3,
            maxLength: 1000,
            decoration: const InputDecoration(
              hintText:
                  'Nima noto‘g‘ri? Masalan: nasiya ko‘rinmadi, kassadagi summa boshqacha...',
            ),
          ),
          TextField(
            controller: correct,
            maxLength: 300,
            decoration: const InputDecoration(
              labelText: 'Aslida nimani so‘ragandingiz? (ixtiyoriy)',
              hintText: 'Masalan: Bugungi tushum',
              helperText: 'AI panelida tasdiqlasangiz, AI buni o‘rganadi',
            ),
          ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('Bekor')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
          child: const Text('Saqlash'),
        ),
      ],
    ),
  );
  final correctText = correct.text.trim();
  ctrl.dispose();
  correct.dispose();
  if (comment == null) return false;
  try {
    await appApiClient.post('/ai/log/$logId/feedback', body: {
      'wrong': true,
      'comment': comment,
      if (correctText.isNotEmpty) 'correct_question': correctText,
    });
    return true;
  } on ApiException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
    return false;
  }
}

/// Namuna AI'ga berilgan savollar tarixi va CSV yuklab olish.
class NamunaAiHistoryDialog extends StatefulWidget {
  const NamunaAiHistoryDialog({super.key});

  static Future<void> show(BuildContext context) => showDialog<void>(
      context: context, builder: (_) => const NamunaAiHistoryDialog());

  @override
  State<NamunaAiHistoryDialog> createState() => _NamunaAiHistoryDialogState();
}

class _NamunaAiHistoryDialogState extends State<NamunaAiHistoryDialog> {
  static const _filters = [
    (null, 'Hammasi'),
    ('not_understood', 'Tushunmagan'),
    ('wrong', 'Noto‘g‘ri deb belgilangan'),
  ];
  String? _only;
  List<Map<String, dynamic>>? _items;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _items = _error = null);
    try {
      final res = await appApiClient.get('/ai/log',
          query: {'limit': '300', if (_only != null) 'only': _only!}) as List;
      if (mounted) setState(() => _items = res.cast<Map<String, dynamic>>());
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _exportCsv() async {
    setState(() => _saving = true);
    try {
      final text = await appApiClient.getText('/ai/log/export',
          query: {if (_only != null) 'only': _only!});
      final bytes = Uint8List.fromList(utf8.encode(text));
      final d = DateTime.now();
      final name =
          'Namuna_AI_savollar_${d.year}_${d.month.toString().padLeft(2, '0')}_${d.day.toString().padLeft(2, '0')}.csv';
      final uri = await FilePicker.saveFile(
          dialogTitle: 'Savollar faylini saqlash',
          fileName: name,
          bytes: bytes);
      if (uri != null && !kIsWeb) {
        // Ba'zi Windows versiyalarida fayl faqat yo'l qaytaradi: o'zimiz yozamiz
        final path = uri.scheme == 'file' ? uri.toFilePath() : uri.path;
        await File(path).writeAsBytes(bytes, flush: true);
      }
      if (uri != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Fayl saqlandi')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Saqlab bo‘lmadi: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _date(String? iso) {
    final d = DateTime.tryParse(iso ?? '');
    if (d == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)}.${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Namuna AI savollari',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: context.inkColor)),
                  ),
                  TextButton.icon(
                    onPressed: _saving ? null : _exportCsv,
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: Text(
                        _saving ? 'Saqlanmoqda...' : 'CSV (Excel) saqlash'),
                  ),
                  IconButton(
                    tooltip: 'Yopish',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final (key, label) in _filters)
                    ChoiceChip(
                      label: Text(label),
                      selected: _only == key,
                      onSelected: (_) {
                        _only = key;
                        _load();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: _error != null
                    ? Center(
                        child: Text(_error!,
                            style: const TextStyle(color: AppColors.danger)))
                    : items == null
                        ? const Center(child: CircularProgressIndicator())
                        : items.isEmpty
                            ? Center(
                                child: Text('Hozircha savol yo‘q',
                                    style:
                                        TextStyle(color: context.mutedColor)))
                            : ListView.separated(
                                itemCount: items.length,
                                separatorBuilder: (_, __) =>
                                    Divider(color: context.borderColor),
                                itemBuilder: (context, i) {
                                  final x = items[i];
                                  final wrong = x['marked_wrong'] == true;
                                  final understood = x['understood'] != false;
                                  return Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 6),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text('${x['question']}',
                                                  style: TextStyle(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: context.inkColor)),
                                            ),
                                            if (!understood)
                                              _badge('Tushunmagan',
                                                  AppColors.warning),
                                            if (wrong)
                                              _badge('Noto‘g‘ri',
                                                  AppColors.danger),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text('${x['answer']}',
                                            style: TextStyle(
                                                fontSize: 13,
                                                color: context.inkColor)),
                                        if ((x['feedback'] ?? '')
                                            .toString()
                                            .isNotEmpty)
                                          Text('Izoh: ${x['feedback']}',
                                              style: const TextStyle(
                                                  fontSize: 12.5,
                                                  color: AppColors.danger)),
                                        Text(
                                            '${_date(x['created_at'] as String?)} • ${x['user_name'] ?? ''}',
                                            style: TextStyle(
                                                fontSize: 11.5,
                                                color: context.mutedColor)),
                                      ],
                                    ),
                                  );
                                },
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _badge(String text, Color color) => Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: 11, color: color, fontWeight: FontWeight.w700)),
      );
}
