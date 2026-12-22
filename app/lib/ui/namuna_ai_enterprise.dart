import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/api_client.dart';
import '../data/repository_factory.dart';

/// Phase 6: Multi-Agent Enterprise AI Ecosystem (Director, Inventory, Guardian, Pricing, Docs, Simulator, Graph, Search).
class NamunaAiEnterpriseDialog extends StatefulWidget {
  const NamunaAiEnterpriseDialog({super.key});

  static Future<void> show(BuildContext context) => showDialog(
        context: context,
        builder: (_) => const NamunaAiEnterpriseDialog(),
      );

  @override
  State<NamunaAiEnterpriseDialog> createState() =>
      _NamunaAiEnterpriseDialogState();
}

class _NamunaAiEnterpriseDialogState extends State<NamunaAiEnterpriseDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  final _dirCtrl =
      TextEditingController(text: 'Ombor, moliya va mijozlar holatini tekshir');
  Map<String, dynamic>? _dirRes;
  Map<String, dynamic>? _inv;
  Map<String, dynamic>? _fin;
  Map<String, dynamic>? _cust;
  Map<String, dynamic>? _price;
  Map<String, dynamic>? _prod;
  Map<String, dynamic>? _diag;
  Map<String, dynamic>? _graph;
  List<Map<String, dynamic>> _workflows = [];
  List<Map<String, dynamic>> _agents = [];
  String? _runningAgent;

  final _searchCtrl = TextEditingController();
  Map<String, dynamic>? _searchRes;

  final _simPriceCtrl = TextEditingController(text: '5');
  final _simVolCtrl = TextEditingController(text: '10');
  Map<String, dynamic>? _simRes;

  Map<String, dynamic>? _docRes;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 5, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _dirCtrl.dispose();
    _searchCtrl.dispose();
    _simPriceCtrl.dispose();
    _simVolCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await Future.wait([
        appApiClient.get('/ai/enterprise/inventory'),
        appApiClient.get('/ai/enterprise/finance-guardian'),
        appApiClient.get('/ai/enterprise/customers'),
        appApiClient.get('/ai/enterprise/pricing'),
        appApiClient.get('/ai/enterprise/production'),
        appApiClient.get('/ai/enterprise/diagnostics'),
        appApiClient.get('/ai/enterprise/knowledge-graph'),
        appApiClient.get('/ai/enterprise/workflows'),
      ]);
      if (!mounted) return;
      setState(() {
        _inv = Map<String, dynamic>.from(res[0] as Map);
        _fin = Map<String, dynamic>.from(res[1] as Map);
        _cust = Map<String, dynamic>.from(res[2] as Map);
        _price = Map<String, dynamic>.from(res[3] as Map);
        _prod = Map<String, dynamic>.from(res[4] as Map);
        _diag = Map<String, dynamic>.from(res[5] as Map);
        _graph = Map<String, dynamic>.from(res[6] as Map);
        _workflows = (res[7] as List).cast<Map<String, dynamic>>();
        _loading = false;
      });
      final agents = await appApiClient.get('/ai/enterprise/agents');
      if (mounted) {
        setState(() => _agents = (agents as List).cast<Map<String, dynamic>>());
      }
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
          _error = 'Enterprise AI ma’lumotlari yuklanmadi.';
          _loading = false;
        });
      }
    }
  }

  Future<void> _runDirector() async {
    final cmd = _dirCtrl.text.trim();
    if (cmd.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final r = await appApiClient.post('/ai/enterprise/director/coordinate',
          body: {'command': cmd, 'period': 'monthly'});
      if (mounted) {
        setState(() {
          _dirRes = Map<String, dynamic>.from(r as Map);
          _busy = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _runSearch() async {
    final q = _searchCtrl.text.trim();
    if (q.length < 2 || _busy) return;
    setState(() => _busy = true);
    try {
      final r = await appApiClient
          .get('/ai/enterprise/search?q=${Uri.encodeQueryComponent(q)}');
      if (mounted) {
        setState(() {
          _searchRes = Map<String, dynamic>.from(r as Map);
          _busy = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _runSim() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final r = await appApiClient.post('/ai/enterprise/simulate', body: {
        'price_change_pct': double.tryParse(_simPriceCtrl.text) ?? 0,
        'volume_change_pct': double.tryParse(_simVolCtrl.text) ?? 0,
        'days': 30,
      });
      if (mounted) {
        setState(() {
          _simRes = Map<String, dynamic>.from(r as Map);
          _busy = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _pickDocument() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Hujjat tanlang (PDF, Excel, Word, CSV, Rasm)',
      type: FileType.custom,
      allowedExtensions: [
        'pdf',
        'xlsx',
        'docx',
        'csv',
        'txt',
        'png',
        'jpg',
        'jpeg',
        'webp'
      ],
    );
    if (picked == null) return;
    final bytes = await picked.xFile.readAsBytes();
    setState(() => _busy = true);
    try {
      final r = await appApiClient.uploadFile(
        '/ai/enterprise/documents/analyze',
        bytes,
        picked.name,
        fields: {'question': 'Hujjatni tahlil qil'},
      );
      if (mounted) {
        setState(() {
          _docRes = Map<String, dynamic>.from(r as Map);
          _busy = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920, maxHeight: 700),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
              child: Row(
                children: [
                  const Icon(Icons.hub_rounded, color: Color(0xFF10B981)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Enterprise AI Ecosystem (Multi-Agent)',
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: context.inkColor),
                    ),
                  ),
                  IconButton(
                      onPressed: _loadAll,
                      icon: const Icon(Icons.refresh_rounded)),
                  IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            TabBar(
              controller: _tabs,
              isScrollable: true,
              tabs: const [
                Tab(text: 'AI Direktor'),
                Tab(text: 'Bo‘lim Agentlari'),
                Tab(text: 'Hujjat & Qidiruv'),
                Tab(text: 'Simulyator'),
                Tab(text: 'Grafik, Workflow & Diagnostika'),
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
                            _directorTab(context),
                            _domainTab(context),
                            _docSearchTab(context),
                            _simTab(context),
                            _diagTab(context),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _directorTab(BuildContext context) {
    final reports = ((_dirRes?['agent_reports'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _dirCtrl,
                decoration: const InputDecoration(
                    labelText: 'Director Agentga topshiriq',
                    border: OutlineInputBorder()),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: _busy ? null : _runDirector,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Boshqarish'),
            ),
          ],
        ),
        if (_dirRes != null) ...[
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              title: Text('${_dirRes!['summary']}'),
              subtitle: Text(
                  'Jalb qilingan agentlar: ${(_dirRes!['agents_invoked'] as List).join(', ')}'),
            ),
          ),
          for (final rep in reports)
            Card(
              child: ListTile(
                title: Text('${rep['title']}'),
                subtitle: Text('${(rep['data'] as Map)['summary'] ?? ''}'),
              ),
            ),
        ],
      ],
    );
  }

  static const _departments = {
    'warehouse': 'Ombor bo‘limi',
    'sales': 'Savdo bo‘limi',
    'finance': 'Moliya bo‘limi',
    'customer': 'Mijozlar bo‘limi',
    'production': 'Ishlab chiqarish',
    'operations': 'Xodimlar va yetkazish',
  };

  /// Agentni ishga tushiradi (faqat o'qiydi) va natijani ko'rsatadi.
  Future<void> _runAgent(Map<String, dynamic> a) async {
    if (_runningAgent != null) return;
    setState(() => _runningAgent = a['name'] as String);
    try {
      final r = await appApiClient.post('/ai/enterprise/agents/delegate',
          body: {'caller_agent': 'user', 'target_agent': a['name']});
      final data = Map<String, dynamic>.from((r as Map)['data'] as Map);
      if (!mounted) return;
      final rows = ((data['rows'] as List?) ?? const []).cast<Map>();
      final findings = ((data['findings'] as List?) ?? const []).cast<Map>();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('${a['title']}'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SelectableText('${data['summary'] ?? 'Natija tayyor.'}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  for (final x in rows.take(15))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${x['label']}'),
                      subtitle: (x['note'] ?? '').toString().isEmpty
                          ? null
                          : Text('${x['note']}'),
                      trailing: Text('${x['value'] ?? ''}'),
                    ),
                  for (final f in findings.take(10))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('[${f['severity_label']}] ${f['title']}'),
                      subtitle: Text(
                          '${f['detail']} Tavsiya: ${f['recommendation']}'),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Yopish'))
          ],
        ),
      );
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _runningAgent = null);
    }
  }

  Widget _agentsSection(BuildContext context) {
    if (_agents.isEmpty) return const SizedBox.shrink();
    final specialists =
        _agents.where((a) => a['type'] == 'specialist').toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: Text(
              'Barcha agentlar: ${_agents.length} ta (9 asosiy + ${specialists.length} mutaxassis). '
              'Agentlar faqat tahlil qiladi, hech narsani o‘zgartirmaydi.',
              style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        for (final dep in _departments.entries)
          Card(
            child: ExpansionTile(
              title: Text(dep.value),
              subtitle: Text(
                  '${specialists.where((a) => a['department'] == dep.key).length} ta agent'),
              children: [
                for (final a
                    in specialists.where((a) => a['department'] == dep.key))
                  ListTile(
                    title: Text('${a['title']}'),
                    subtitle: Text('${a['description']}'),
                    trailing: _runningAgent == a['name']
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : IconButton(
                            tooltip: 'Ishga tushirish',
                            icon: const Icon(Icons.play_arrow_rounded),
                            onPressed: _runningAgent == null
                                ? () => _runAgent(a)
                                : null,
                          ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _domainTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _agentsSection(context),
        Card(
            child: ListTile(
                title: const Text('Smart Inventory'),
                subtitle: Text('${_inv?['summary'] ?? ''}'))),
        Card(
            child: ListTile(
                title: const Text('Financial Guardian'),
                subtitle: Text('${_fin?['summary'] ?? ''}'))),
        Card(
            child: ListTile(
                title: const Text('Customer Intelligence'),
                subtitle: Text('${_cust?['summary'] ?? ''}'))),
        Card(
            child: ListTile(
                title: const Text('Smart Pricing'),
                subtitle: Text('${_price?['summary'] ?? ''}'))),
        Card(
            child: ListTile(
                title: const Text('Production Intelligence'),
                subtitle: Text('${_prod?['summary'] ?? ''}'))),
      ],
    );
  }

  Widget _docSearchTab(BuildContext context) {
    final hits = ((_searchRes?['results'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : _pickDocument,
              icon: const Icon(Icons.upload_file_rounded),
              label: const Text('Hujjat tahlili (PDF/Excel/Word/Rasm)'),
            ),
          ],
        ),
        if (_docRes != null) ...[
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              title: Text('${_docRes!['summary']}'),
              subtitle: Text('${_docRes!['extracted_text'] ?? ''}'),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                decoration: const InputDecoration(
                    labelText: 'Butun ERP bo‘yicha Smart Search',
                    border: OutlineInputBorder()),
                onSubmitted: (_) => _runSearch(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
                onPressed: _busy ? null : _runSearch,
                child: const Text('Qidirish')),
          ],
        ),
        for (final h in hits)
          Card(
            child: ListTile(
              title: Text('${h['title']} [${h['module']}]'),
              subtitle: Text('${h['subtitle']}'),
            ),
          ),
      ],
    );
  }

  Widget _simTab(BuildContext context) {
    final base = (_simRes?['baseline'] as Map?) ?? const {};
    final proj = (_simRes?['projected'] as Map?) ?? const {};
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Xavfsiz Business Simulator — haqiqiy bazaga hech qanday o‘zgartirish kiritmaydi.',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _simPriceCtrl,
                decoration: const InputDecoration(
                    labelText: 'Narx o‘zgarishi (%)',
                    border: OutlineInputBorder()),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _simVolCtrl,
                decoration: const InputDecoration(
                    labelText: 'Savdo hajmi o‘zgarishi (%)',
                    border: OutlineInputBorder()),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
                onPressed: _busy ? null : _runSim,
                child: const Text('Hisoblash')),
          ],
        ),
        if (_simRes != null) ...[
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              title: Text(
                  'Joriy 30 kunlik sof foyda: ${money(base['net_profit'] ?? 0)}'),
              subtitle: Text(
                  'Prognoz sof foyda: ${money(proj['net_profit'] ?? 0)} (Farq: ${money(proj['profit_delta'] ?? 0)})'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _diagTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ListTile(
            title: Text('AI Self-Diagnostics: ${_diag?['health'] ?? '-'}'),
            subtitle: Text(
                '7 kunlik so‘rovlar: ${_diag?['total_requests_7d'] ?? 0} | Xatolar: ${_diag?['errors_7d'] ?? 0} | O‘rtacha tezlik: ${_diag?['avg_latency_ms'] ?? 0} ms'),
          ),
        ),
        Card(
          child: ListTile(
            title: const Text('Knowledge Graph'),
            subtitle: Text(
                'Tugunlar (Nodes): ${_graph?['nodes_count'] ?? 0} | Bog‘lanishlar (Edges): ${_graph?['edges_count'] ?? 0}'),
          ),
        ),
        Card(
          child: ListTile(
            title: Text('Workflow Builder (${_workflows.length} ta jarayon)'),
            subtitle: Text(_workflows.isEmpty
                ? 'Hozircha workflow yo‘q'
                : _workflows
                    .map((w) => '${w['name']} (${w['trigger_type']})')
                    .join(', ')),
          ),
        ),
      ],
    );
  }
}
