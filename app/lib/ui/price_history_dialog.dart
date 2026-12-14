import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/repository_factory.dart';

/// Mahsulot narxi va tannarxi o'zgarishlari tarixi (kim, qachon, qanchadan qanchaga).
/// [productId] berilmasa barcha mahsulotlar bo'yicha oxirgi o'zgarishlar ko'rsatiladi.
class PriceHistoryDialog extends StatefulWidget {
  const PriceHistoryDialog({super.key, this.productId, this.productName});

  final int? productId;
  final String? productName;

  static Future<void> show(BuildContext context, {int? productId, String? productName}) {
    return showDialog(
      context: context,
      builder: (_) => PriceHistoryDialog(productId: productId, productName: productName),
    );
  }

  @override
  State<PriceHistoryDialog> createState() => _PriceHistoryDialogState();
}

class _PriceHistoryDialogState extends State<PriceHistoryDialog> {
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final path = widget.productId == null
        ? '/products/price-history'
        : '/products/${widget.productId}/price-history';
    final res = await appApiClient.get(path);
    if (res is List) {
      return res.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return [];
  }

  String _val(dynamic v) => v == null ? '—' : money((v as num).toDouble());

  String _when(dynamic iso) {
    final dt = DateTime.tryParse('${iso ?? ''}');
    return dt == null ? '' : formatDateTime(dt.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.productId == null
        ? 'Narx o‘zgarishlari (barcha mahsulotlar)'
        : 'Narx tarixi: ${widget.productName ?? ''}';
    return AlertDialog(
      backgroundColor: context.dialogBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
      content: SizedBox(
        width: 560,
        height: 460,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return Center(
                child: Text('Tarixni yuklab bo‘lmadi: ${snap.error}',
                    textAlign: TextAlign.center, style: const TextStyle(color: AppColors.danger)),
              );
            }
            final rows = snap.data ?? const [];
            if (rows.isEmpty) {
              return Center(
                child: Text('Hozircha narx o‘zgarishi yozilmagan.\n'
                    'Bundan keyin har bir o‘zgarish shu yerda ko‘rinadi.',
                    textAlign: TextAlign.center, style: TextStyle(color: context.mutedColor)),
              );
            }
            return ListView.separated(
              itemCount: rows.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final r = rows[i];
                final oldV = (r['old_value'] as num?)?.toDouble();
                final newV = (r['new_value'] as num?)?.toDouble();
                final down = oldV != null && newV != null && newV < oldV;
                return ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: Icon(
                    down ? Icons.trending_down_rounded : Icons.trending_up_rounded,
                    color: down ? AppColors.danger : const Color(0xFF10B981),
                  ),
                  title: Text(
                    widget.productId == null
                        ? '${r['product_name'] ?? ''} — ${r['field_label'] ?? r['field']}'
                        : '${r['field_label'] ?? r['field']}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    '${_val(r['old_value'])}  →  ${_val(r['new_value'])}\n'
                    '${r['source_label'] ?? ''} · ${r['user_name'] ?? 'Tizim'} · ${_when(r['created_at'])}',
                  ),
                  isThreeLine: true,
                );
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Yopish')),
      ],
    );
  }
}
