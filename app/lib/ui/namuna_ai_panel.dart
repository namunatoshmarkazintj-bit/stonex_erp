import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../data/api_client.dart';
import '../data/repository_factory.dart';
import 'namuna_ai_history.dart';

/// Namuna AI boshqaruv paneli: faoliyat, vositalar, amallar, xatolar, tezlik, baholar,
/// bilimlar bazasi holati, o'rganish takliflari va sozlamalar (server: /ai/panel, /ai/settings, /ai/learning).
class NamunaAiPanelDialog extends StatefulWidget {
  const NamunaAiPanelDialog({super.key, this.load});

  /// Testlar uchun: yo'l -> javob. Bo'lmasa server.
  final Future<dynamic> Function(String method, String path, {Object? body})?
      load;

  static Future<void> show(BuildContext context) => showDialog<void>(
      context: context, builder: (_) => const NamunaAiPanelDialog());

  @override
  State<NamunaAiPanelDialog> createState() => _NamunaAiPanelDialogState();
}

class _NamunaAiPanelDialogState extends State<NamunaAiPanelDialog> {
  Map<String, dynamic>? _panel;
  Map<String, dynamic>? _settings;
  List<Map<String, dynamic>>? _learning;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<dynamic> _call(String method, String path, {Object? body}) {
    if (widget.load != null) return widget.load!(method, path, body: body);
    switch (method) {
      case 'PUT':
        return appApiClient.put(path, body: body);
      case 'POST':
        return appApiClient.post(path, body: body);
      default:
        return appApiClient.get(path);
    }
  }

  Future<void> _reload() async {
    setState(() => _error = null);
    try {
      final results = await Future.wait([
        _call('GET', '/ai/panel'),
        _call('GET', '/ai/settings'),
        _call('GET', '/ai/learning'),
      ]);
      if (!mounted) return;
      setState(() {
        _panel = Map<String, dynamic>.from(results[0] as Map);
        _settings = Map<String, dynamic>.from(results[1] as Map);
        _learning = (results[2] as List).cast<Map<String, dynamic>>();
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _error = e.status == 404
            ? 'Server hali yangilanmagan: panel yangi versiyadan keyin ishlaydi.'
            : e.message);
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Ma’lumot olib bo‘lmadi.');
    }
  }

  Future<void> _saveSettings(Map<String, dynamic> change) async {
    setState(() => _busy = true);
    try {
      final res = await _call('PUT', '/ai/settings', body: change);
      if (mounted) {
        setState(() => _settings = Map<String, dynamic>.from(res as Map));
      }
    } on ApiException catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _review(int id, bool approve) async {
    setState(() => _busy = true);
    try {
      await _call('POST', '/ai/learning/$id/${approve ? 'approve' : 'reject'}');
      _snack(
          approve ? 'Tasdiqlandi: AI endi bu iborani tushunadi' : 'Rad etildi');
      await _reload();
    } on ApiException catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 720),
        child: DefaultTabController(
          length: 5,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 0),
                child: Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded, color: context.inkColor),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('Namuna AI boshqaruv paneli',
                          style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: context.inkColor)),
                    ),
                    IconButton(
                        tooltip: 'Yangilash',
                        onPressed: _busy ? null : _reload,
                        icon: const Icon(Icons.refresh_rounded)),
                    IconButton(
                        tooltip: 'Yopish',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded)),
                  ],
                ),
              ),
              const TabBar(isScrollable: true, tabs: [
                Tab(text: 'Umumiy'),
                Tab(text: 'Amallar'),
                Tab(text: 'Xatolar'),
                Tab(text: 'O‘rganish'),
                Tab(text: 'Sozlamalar'),
              ]),
              Expanded(child: _body(context)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_error != null) {
      return Center(
          child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(_error!, textAlign: TextAlign.center)));
    }
    final p = _panel;
    if (p == null) return const Center(child: CircularProgressIndicator());
    return TabBarView(children: [
      _overview(context, p),
      _actions(context, p),
      _errors(context, p),
      _learningTab(context),
      _settingsTab(context),
    ]);
  }

  Widget _tile(BuildContext context, String label, String value,
      {String? note}) {
    return Container(
      width: 180,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(fontSize: 12, color: context.mutedColor)),
          const SizedBox(height: 4),
          Text(value,
              style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: context.inkColor)),
          if (note != null)
            Text(note,
                style: TextStyle(fontSize: 11.5, color: context.mutedColor)),
        ],
      ),
    );
  }

  Widget _line(BuildContext context, String a, String b, {String? note}) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.borderColor))),
      child: Row(children: [
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(a, style: TextStyle(fontSize: 13.5, color: context.inkColor)),
            if (note != null && note.isNotEmpty)
              Text(note,
                  style: TextStyle(fontSize: 12, color: context.mutedColor)),
          ]),
        ),
        const SizedBox(width: 12),
        Text(b,
            style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: context.inkColor)),
      ]),
    );
  }

  Widget _section(BuildContext context, String title) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 6),
        child: Text(title,
            style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: context.inkColor)),
      );

  Widget _overview(BuildContext context, Map<String, dynamic> p) {
    final a = Map<String, dynamic>.from(p['activity'] as Map);
    final r = Map<String, dynamic>.from(p['ratings'] as Map);
    final s = Map<String, dynamic>.from(p['speed'] as Map);
    final k = Map<String, dynamic>.from(p['knowledge'] as Map);
    final stats = Map<String, dynamic>.from((k['stats'] as Map?) ?? const {});
    final tools = ((p['tools'] as List?) ?? const []).cast<Map>();
    final tokens = Map<String, dynamic>.from(p['tokens'] as Map);
    final learning = Map<String, dynamic>.from(p['learning'] as Map);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Oxirgi ${p['period_days']} kun',
            style: TextStyle(fontSize: 12.5, color: context.mutedColor)),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 10, children: [
          _tile(context, 'Savollar', '${a['questions']}',
              note: 'tushunildi ${a['understood_pct']}%'),
          _tile(context, 'Tushunilmadi', '${a['not_understood']}'),
          _tile(context, 'Javob tezligi',
              s['avg_ms'] == null ? '—' : '${s['avg_ms']} ms',
              note:
                  s['p95_ms'] == null ? null : '95%: ${s['p95_ms']} ms gacha'),
          _tile(context, 'Baholar', '👍 ${r['good']}  👎 ${r['wrong']}',
              note: '${r['unrated']} ta baholanmagan'),
          _tile(context, 'Token sarfi', '${tokens['used']}',
              note: 'tashqi model yo‘q'),
          _tile(context, 'O‘rganish', '${learning['pending']} ta',
              note: 'tasdiq kutmoqda, ${learning['approved']} ta tasdiqlangan'),
        ]),
        const SizedBox(height: 6),
        Text('${tokens['note']}',
            style: TextStyle(fontSize: 12, color: context.mutedColor)),
        _section(context, 'Ko‘p ishlatilgan vositalar (tool chaqiruvlari)'),
        if (tools.isEmpty)
          Text('Hali yo‘q', style: TextStyle(color: context.mutedColor)),
        for (final t in tools) _line(context, '${t['tool']}', '${t['count']}'),
        _section(context, 'Bilimlar bazasi holati'),
        _line(context, 'Yangilangan', '${k['generated_at'] ?? '—'}'),
        _line(context, 'Server versiyasi', '${k['server_version'] ?? '—'}'),
        _line(context, 'Modullar / API / jadvallar',
            '${k['modules']} / ${stats['api'] ?? '—'} / ${stats['tables'] ?? '—'}'),
        _line(context, 'Ma’lum kamchiliklar', '${k['known_issues']} ta'),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => NamunaAiHistoryDialog.show(context),
            icon: const Icon(Icons.history_rounded, size: 16),
            label: const Text('Savollar tarixi va CSV'),
          ),
        ),
      ],
    );
  }

  static const _statusNames = {
    'pending': 'tasdiq kutmoqda',
    'executed': 'bajarildi',
    'failed': 'bajarilmadi',
    'cancelled': 'bekor qilindi',
    'expired': 'muddati o‘tdi',
  };

  Widget _actions(BuildContext context, Map<String, dynamic> p) {
    final a = Map<String, dynamic>.from(p['actions'] as Map);
    final by = Map<String, dynamic>.from(a['by_status'] as Map);
    final recent = ((a['recent'] as List?) ?? const []).cast<Map>();
    return ListView(padding: const EdgeInsets.all(20), children: [
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (final e in by.entries)
          _tile(context, _statusNames[e.key] ?? e.key, '${e.value}'),
        if (by.isEmpty)
          Text('Hali amal yo‘q', style: TextStyle(color: context.mutedColor)),
      ]),
      _section(context, 'Oxirgi amallar (audit)'),
      for (final x in recent)
        _line(context, '#${x['id']} ${x['summary'] ?? x['tool']}',
            _statusNames[x['status']] ?? '${x['status']}',
            note: [x['user'], x['created_at'], x['error']]
                .where((v) => v != null && '$v'.isNotEmpty)
                .join(' · ')),
    ]);
  }

  Widget _errors(BuildContext context, Map<String, dynamic> p) {
    final e = Map<String, dynamic>.from(p['errors'] as Map);
    final recent = ((e['recent'] as List?) ?? const []).cast<Map>();
    return ListView(padding: const EdgeInsets.all(20), children: [
      _tile(context, 'Xatolar', '${e['count']}',
          note: 'ichki xatolar va bajarilmagan amallar'),
      const SizedBox(height: 8),
      if (recent.isEmpty)
        Text('Xato yo‘q', style: TextStyle(color: context.mutedColor)),
      for (final x in recent)
        _line(context, '${x['question'] ?? ''}', '',
            note: '${x['error'] ?? ''} · ${x['created_at'] ?? ''}'),
    ]);
  }

  Widget _learningTab(BuildContext context) {
    final items = _learning ?? const [];
    final pending = items.where((x) => x['status'] == 'pending').toList();
    final done = items.where((x) => x['status'] != 'pending').toList();
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text(
          'AI faqat siz tasdiqlagan iboralarni ishlatadi. Ibora faqat ma’lumot ko‘rish, hisobot yoki oyna ochishga '
          'bog‘lanadi — savdo, to‘lov kabi amallarga emas. AI o‘z kodini va baza tuzilmasini o‘zgartirmaydi.',
          style: TextStyle(fontSize: 12.5, color: context.mutedColor)),
      _section(context, 'Tasdiq kutayotganlar (${pending.length})'),
      if (pending.isEmpty)
        Text('Yo‘q', style: TextStyle(color: context.mutedColor)),
      for (final x in pending)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.borderColor))),
          child: Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('«${x['phrase']}»',
                        style:
                            TextStyle(fontSize: 13.5, color: context.inkColor)),
                    Text('= «${x['meaning']}»  ·  ${x['source']}',
                        style:
                            TextStyle(fontSize: 12, color: context.mutedColor)),
                  ]),
            ),
            TextButton(
                onPressed: _busy ? null : () => _review(x['id'] as int, false),
                child: const Text('Rad etish')),
            FilledButton(
                onPressed: _busy ? null : () => _review(x['id'] as int, true),
                child: const Text('Tasdiqlash')),
          ]),
        ),
      _section(context, 'Ko‘rib chiqilganlar'),
      for (final x in done.take(30))
        _line(context, '«${x['phrase']}» = «${x['meaning']}»',
            x['status'] == 'approved' ? 'tasdiqlangan' : 'rad etilgan',
            note: x['reviewed_by'] as String?),
    ]);
  }

  Widget _settingsTab(BuildContext context) {
    final s = _settings ?? const {};
    final style = s['answer_style'] as String? ?? 'normal';
    return ListView(padding: const EdgeInsets.all(20), children: [
      _section(context, 'Javob shakli'),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'short', label: Text('Qisqa')),
          ButtonSegment(value: 'normal', label: Text('Oddiy')),
          ButtonSegment(value: 'detailed', label: Text('Batafsil')),
        ],
        selected: {style},
        onSelectionChanged:
            _busy ? null : (v) => _saveSettings({'answer_style': v.first}),
      ),
      const SizedBox(height: 16),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Menga AI ogohlantirishlari ko‘rinsin'),
        subtitle: const Text('Yangi nasiya, tovar tugashi, kunlik muammolar'),
        value: s['alerts_enabled'] != false,
        onChanged: _busy ? null : (v) => _saveSettings({'alerts_enabled': v}),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('AI ogohlantirishlari yozilsin (hamma uchun)'),
        subtitle: const Text('O‘chirilsa, AI yangi ogohlantirish yozmaydi'),
        value: s['alerts_global'] != false,
        onChanged: _busy ? null : (v) => _saveSettings({'alerts_global': v}),
      ),
    ]);
  }
}
