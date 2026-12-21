import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../data/api_client.dart';
import '../data/repository_factory.dart';

/// Phase 4: Avtonom AI Agent, Vazifalar avtomatlashtiruvi, Biznes maslahatchi, Audit va Error Recovery.
class NamunaAiAutomationDialog extends StatefulWidget {
  const NamunaAiAutomationDialog({super.key});

  static Future<void> show(BuildContext context) => showDialog(
        context: context,
        builder: (_) => const NamunaAiAutomationDialog(),
      );

  @override
  State<NamunaAiAutomationDialog> createState() =>
      _NamunaAiAutomationDialogState();
}

class _NamunaAiAutomationDialogState extends State<NamunaAiAutomationDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  int _level = 2;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  final _multiCtrl = TextEditingController(
      text: 'Bugungi savdolarni tahlil qil, qarzdorlarni aniqlab, umumiy hisobot tayyorla');
  Map<String, dynamic>? _multiResult;

  List<Map<String, dynamic>> _tasks = [];
  Map<String, dynamic>? _advisor;
  Map<String, dynamic>? _proactive;
  List<Map<String, dynamic>> _audit = [];
  Map<String, dynamic>? _recovery;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _multiCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        appApiClient.get('/ai/agent/autonomy'),
        appApiClient.get('/ai/agent/tasks'),
        appApiClient.get('/ai/agent/advisor'),
        appApiClient.get('/ai/agent/audit?limit=50'),
        appApiClient.get('/ai/agent/recovery'),
      ]);
      if (!mounted) return;
      setState(() {
        _level = ((results[0] as Map)['level'] as num?)?.toInt() ?? 2;
        _tasks = (results[1] as List).cast<Map<String, dynamic>>();
        _advisor = Map<String, dynamic>.from(results[2] as Map);
        _audit = (results[3] as List).cast<Map<String, dynamic>>();
        _recovery = Map<String, dynamic>.from(results[4] as Map);
        _loading = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Ma’lumotlarni yuklab bo‘lmadi.';
          _loading = false;
        });
      }
    }
  }

  Future<void> _setLevel(int lvl) async {
    setState(() => _busy = true);
    try {
      await appApiClient.put('/ai/agent/autonomy', body: {'level': lvl});
      if (!mounted) return;
      setState(() {
        _level = lvl;
        _busy = false;
      });
      await _loadAll();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _runMultiStep() async {
    final cmd = _multiCtrl.text.trim();
    if (cmd.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final res = await appApiClient.post('/ai/agent/execute',
          body: {'command': cmd, 'autonomy_level': _level});
      if (!mounted) return;
      setState(() {
        _multiResult = Map<String, dynamic>.from(res as Map);
        _busy = false;
      });
      await _loadAll();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _runProactive() async {
    setState(() => _busy = true);
    try {
      final res = await appApiClient.post('/ai/agent/proactive-scan?force=true');
      if (!mounted) return;
      setState(() {
        _proactive = Map<String, dynamic>.from(res as Map);
        _busy = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _createTaskDialog() async {
    final titleCtrl = TextEditingController();
    final cmdCtrl = TextEditingController();
    String sched = 'daily';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Yangi avtomatik vazifa'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Vazifa nomi', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: cmdCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                      labelText: 'AI buyrug‘i', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: sched,
                  decoration: const InputDecoration(
                      labelText: 'Jadval turi', border: OutlineInputBorder()),
                  items: const [
                    DropdownMenuItem(value: 'once', child: Text('Bir martalik')),
                    DropdownMenuItem(value: 'daily', child: Text('Kunlik')),
                    DropdownMenuItem(value: 'weekly', child: Text('Haftalik')),
                    DropdownMenuItem(value: 'monthly', child: Text('Oylik')),
                    DropdownMenuItem(
                        value: 'conditional',
                        child: Text('Shart asosida (kam qoldiq)')),
                  ],
                  onChanged: (v) => setS(() => sched = v ?? 'daily'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Bekor')),
            FilledButton(
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty ||
                    cmdCtrl.text.trim().isEmpty) {
                  return;
                }
                Navigator.pop(ctx);
                await appApiClient.post('/ai/agent/tasks', body: {
                  'title': titleCtrl.text.trim(),
                  'command': cmdCtrl.text.trim(),
                  'schedule_type': sched,
                  'condition': sched == 'conditional'
                      ? {'metric': 'low_stock', 'threshold': 15}
                      : null,
                  'autonomy_level': _level,
                });
                await _loadAll();
              },
              child: const Text('Saqlash'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880, maxHeight: 680),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
              child: Row(
                children: [
                  const Icon(Icons.smart_toy_rounded, color: Color(0xFF10B981)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Avtonom AI Agent va Smart Automation',
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: context.inkColor),
                    ),
                  ),
                  IconButton(
                      onPressed: _loadAll,
                      tooltip: 'Yangilash',
                      icon: const Icon(Icons.refresh_rounded)),
                  IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            TabBar(
              controller: _tabs,
              tabs: const [
                Tab(text: 'Agent & Daraja'),
                Tab(text: 'Vazifalar'),
                Tab(text: 'Maslahat & Proaktiv'),
                Tab(text: 'Audit & Tiklash'),
              ],
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(child: Text(_error!))
                      : TabBarView(
                          controller: _tabs,
                          children: [
                            _buildAgentTab(context),
                            _buildTasksTab(context),
                            _buildAdvisorTab(context),
                            _buildAuditTab(context),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAgentTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Mustaqillik darajasi (Autonomy Level)',
            style: TextStyle(
                fontWeight: FontWeight.w700, color: context.inkColor)),
        const SizedBox(height: 8),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 1, label: Text('1: Faqat o‘qish')),
            ButtonSegment(value: 2, label: Text('2: Tasdiq bilan')),
            ButtonSegment(value: 3, label: Text('3: Cheklangan avtonomiya')),
          ],
          selected: {_level},
          onSelectionChanged: _busy ? null : (s) => _setLevel(s.first),
        ),
        const SizedBox(height: 16),
        Text('Ko‘p bosqichli buyruq (Multi-Step Execution)',
            style: TextStyle(
                fontWeight: FontWeight.w700, color: context.inkColor)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _multiCtrl,
                decoration: const InputDecoration(border: OutlineInputBorder()),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: _busy ? null : _runMultiStep,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Bajarish'),
            ),
          ],
        ),
        if (_multiResult != null) ...[
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Holat: ${_multiResult!['status']} (${_multiResult!['steps_count']} ta bosqich)',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Text('${_multiResult!['answer']}'),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTasksTab(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              FilledButton.icon(
                onPressed: _createTaskDialog,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Yangi vazifa'),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        await appApiClient.post('/ai/agent/tasks/run-due');
                        await _loadAll();
                        if (mounted) setState(() => _busy = false);
                      },
                icon: const Icon(Icons.schedule_send_rounded),
                label: const Text('Muddati kelganlarini bajarish'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: _tasks.length,
            itemBuilder: (_, i) {
              final t = _tasks[i];
              return Card(
                child: ListTile(
                  title: Text('${t['title']} [${t['schedule_type']}]'),
                  subtitle: Text(
                      'Holat: ${t['last_status']} | Ishga tushgan: ${t['run_count']} marta\n${t['last_result'] ?? t['command']}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Hozir bajarish',
                        icon: const Icon(Icons.play_circle_outline_rounded),
                        onPressed: () async {
                          await appApiClient
                              .post('/ai/agent/tasks/${t['id']}/run');
                          await _loadAll();
                        },
                      ),
                      IconButton(
                        tooltip: 'O‘chirish',
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () async {
                          await appApiClient
                              .delete('/ai/agent/tasks/${t['id']}');
                          await _loadAll();
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildAdvisorTab(BuildContext context) {
    final rows = ((_advisor?['rows'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
    final alerts = ((_proactive?['alerts'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Smart Business Advisor',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: context.inkColor)),
            ),
            FilledButton.icon(
              onPressed: _busy ? null : _runProactive,
              icon: const Icon(Icons.notifications_active_rounded),
              label: const Text('Proaktiv tekshiruv'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_advisor?['answer'] != null) Text('${_advisor!['answer']}'),
        const SizedBox(height: 10),
        for (final r in rows)
          Card(
            child: ListTile(
              title: Text('${r['label']}: ${r['value']}'),
              subtitle: Text('${r['note'] ?? ''}'),
            ),
          ),
        if (alerts.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Proaktiv ogohlantirishlar (${alerts.length})',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          for (final a in alerts)
            Card(
              child: ListTile(
                leading: const Icon(Icons.warning_amber_rounded,
                    color: Color(0xFFF59E0B)),
                title: Text('${a['title']}'),
                subtitle: Text('${a['message']}'),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildAuditTab(BuildContext context) {
    final failedTasks = ((_recovery?['failed_tasks'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (failedTasks.isNotEmpty) ...[
          Text('Xatoli vazifalar (Error Recovery)',
              style: TextStyle(
                  fontWeight: FontWeight.w700, color: context.inkColor)),
          for (final ft in failedTasks)
            Card(
              child: ListTile(
                title: Text('${ft['title']}'),
                subtitle: Text('${ft['explanation']}'),
                trailing: OutlinedButton(
                  onPressed: () async {
                    await appApiClient
                        .post('/ai/agent/tasks/${ft['task_id']}/retry');
                    await _loadAll();
                  },
                  child: const Text('Qayta urinish'),
                ),
              ),
            ),
          const SizedBox(height: 12),
        ],
        Text('AI Audit Log (${_audit.length})',
            style: TextStyle(
                fontWeight: FontWeight.w700, color: context.inkColor)),
        const SizedBox(height: 8),
        for (final a in _audit)
          Card(
            child: ListTile(
              title: Text('${a['function_name']} [${a['status']}]'),
              subtitle: Text(
                  '${a['user_name']} • Level ${a['autonomy_level']} • ${a['command']}'),
              trailing: Text('${a['approved_by_name'] ?? '-'}'),
            ),
          ),
      ],
    );
  }
}
