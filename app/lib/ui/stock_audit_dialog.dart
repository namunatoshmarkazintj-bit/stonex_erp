import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../data/api_client.dart';
import '../data/repository_factory.dart';

/// Kirim-chiqim tekshiruvi (server: GET /stock/audit — faqat o'qiydi).
/// Mahsulot qoldig'i harakatlarga, cheklar omborga mosmi; shubhali xaridlar; manfiy qoldiq.
class StockAuditDialog extends StatefulWidget {
  const StockAuditDialog({super.key, this.load});

  /// Testlar uchun: server o'rniga.
  final Future<dynamic> Function()? load;

  static Future<void> show(BuildContext context) => showDialog<void>(
      context: context, builder: (_) => const StockAuditDialog());

  @override
  State<StockAuditDialog> createState() => _StockAuditDialogState();
}

class _StockAuditDialogState extends State<StockAuditDialog> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _onlyProblems = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _data = null;
      _error = null;
    });
    try {
      final res =
          await (widget.load?.call() ?? appApiClient.get('/stock/audit'));
      if (mounted)
        setState(() => _data = Map<String, dynamic>.from(res as Map));
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _error = e.status == 404
            ? 'Server hali yangilanmagan: tekshiruv yangi versiyadan keyin ishlaydi.'
            : e.message);
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Ma’lumot olib bo‘lmadi.');
    }
  }

  String _date(Object? iso) {
    final d = DateTime.tryParse('${iso ?? ''}');
    if (d == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)}.${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900, maxHeight: 760),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 8, 6),
              child: Row(children: [
                const Icon(Icons.fact_check_rounded),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('Kirim-chiqim tekshiruvi',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                IconButton(
                    tooltip: 'Qayta tekshirish',
                    onPressed: _load,
                    icon: const Icon(Icons.refresh_rounded)),
                IconButton(
                    tooltip: 'Yopish',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded)),
              ]),
            ),
            const Divider(height: 1),
            Expanded(child: _body(context)),
          ],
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
    final d = _data;
    if (d == null) return const Center(child: CircularProgressIndicator());
    final s = Map<String, dynamic>.from(d['summary'] as Map);
    final ok = s['hammasi_togri'] == true;
    List<Map> list(String k) => ((d[k] as List?) ?? const []).cast<Map>();
    final products = list('products')
        .where((p) => !_onlyProblems || p['farq'] != '0')
        .toList();

    Widget tile(String label, Object value, {bool bad = false}) => Container(
          width: 160,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: bad ? const Color(0xFFFEE2E2) : context.cardColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: bad ? const Color(0xFFDC2626) : context.borderColor),
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label,
                style: TextStyle(fontSize: 12, color: context.mutedColor)),
            Text('$value',
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: bad ? const Color(0xFFB91C1C) : context.inkColor)),
          ]),
        );
    Widget section(String title) => Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 6),
          child: Text(title,
              style:
                  const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        );
    Widget line(String a, String b, {String? note, Color? color}) => Container(
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.borderColor))),
          child: Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(a, style: const TextStyle(fontSize: 13.5)),
                    if (note != null && note.isNotEmpty)
                      Text(note,
                          style: TextStyle(
                              fontSize: 12, color: context.mutedColor)),
                  ]),
            ),
            const SizedBox(width: 10),
            Text(b,
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w700, color: color)),
          ]),
        );

    int n(String k) => (s[k] as num?)?.toInt() ?? 0;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: ok ? AppColors.greenSoft : const Color(0xFFFEF3C7),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(children: [
            Icon(ok ? Icons.verified_rounded : Icons.warning_amber_rounded,
                color: ok ? AppColors.green : const Color(0xFFB45309)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                ok
                    ? 'Hammasi to‘g‘ri: ${n('mahsulotlar')} ta mahsulotning kirim-chiqimi qoldiqqa mos, cheklar omborga to‘g‘ri yozilgan.'
                    : 'Farqlar topildi — quyida batafsil. Tekshiruv hech narsani o‘zgartirmaydi.',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 10, runSpacing: 10, children: [
          tile('Mahsulotlar', n('mahsulotlar')),
          tile('Qoldiq farqi', n('qoldiq_farqi'), bad: n('qoldiq_farqi') > 0),
          tile('Chek farqi', n('chek_farqi'), bad: n('chek_farqi') > 0),
          tile('Egasiz harakat', n('egasiz_harakat'),
              bad: n('egasiz_harakat') > 0),
          tile('Shubhali xarid', n('shubhali_xarid'),
              bad: n('shubhali_xarid') > 0),
          tile('Manfiy qoldiq', n('manfiy_qoldiq'),
              bad: n('manfiy_qoldiq') > 0),
        ]),
        if (list('sale_mismatch').isNotEmpty) ...[
          section('Cheklar omborga noto‘g‘ri yozilgan'),
          for (final x in list('sale_mismatch'))
            line('Chek #${x['sale_id']} — ${x['name']}',
                'chekda ${x['chekda']} ${x['unit']}',
                note:
                    'ombordan chiqqan: ${x['ombordan_chiqqan']} ${x['unit']}, kutilgan: ${x['kutilgan']} · ${x['status']} · ${_date(x['date'])}',
                color: const Color(0xFFB91C1C)),
        ],
        if (list('suspicious_purchases').isNotEmpty) ...[
          section('Shubhali xaridlar'),
          for (final x in list('suspicious_purchases'))
            line('${x['name']} — ${x['qty']} ${x['unit']}', '${x['sabab']}',
                note: [x['supplier'], _date(x['date'])]
                    .where((v) => v != null && '$v'.isNotEmpty)
                    .join(' · '),
                color: const Color(0xFFB45309)),
        ],
        if (list('orphan_movements').isNotEmpty) ...[
          section('Mavjud bo‘lmagan chekka bog‘langan harakatlar'),
          for (final x in list('orphan_movements'))
            line('Chek #${x['sale_id']} (yo‘q)', '${x['qty']}',
                note: 'mahsulot #${x['product_id']}'),
        ],
        section('Mahsulotlar bo‘yicha kirim va chiqim'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Faqat farqi borlar'),
          value: _onlyProblems,
          onChanged: (v) => setState(() => _onlyProblems = v),
        ),
        if (products.isEmpty)
          Text(_onlyProblems ? 'Farqi bor mahsulot yo‘q.' : 'Mahsulot yo‘q.',
              style: TextStyle(color: context.mutedColor)),
        for (final p in products)
          line(
            '${p['name']}',
            'qoldiq ${p['qoldiq']} ${p['unit']}',
            note:
                'kirim ${p['kirim']} · chiqim ${p['chiqim']} · hisoblangan ${p['hisoblangan']}'
                '${p['farq'] != '0' ? ' · FARQ ${p['farq']}' : ''}'
                '  (${(p['turlar'] as Map).entries.map((e) => '${e.key}: ${e.value}').join(', ')})',
            color: p['farq'] != '0' ? const Color(0xFFB91C1C) : null,
          ),
      ],
    );
  }
}
