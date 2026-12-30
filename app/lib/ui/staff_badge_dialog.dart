import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/brand.dart';
import '../core/theme.dart';
import '../data/repositories.dart';
import '../domain/models.dart';

/// Xodimning eshik skaneri uchun QR kartasi (faqat admin). Kod maxfiy: kartani boshqaga berish
/// boshqa xodim nomidan kirish demakdir. Karta yo'qolsa «Yangi karta» — eskisi darhol ishlamaydi.
class StaffBadgeDialog extends StatefulWidget {
  final AppUser user;
  const StaffBadgeDialog({super.key, required this.user});

  static Future<void> show(BuildContext context, AppUser user) => showDialog(
        context: context,
        builder: (_) => StaffBadgeDialog(user: user),
      );

  @override
  State<StaffBadgeDialog> createState() => _StaffBadgeDialogState();
}

class _StaffBadgeDialogState extends State<StaffBadgeDialog> {
  StaffBadgeInfo? _badge;
  String? _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _load(renew: false);
  }

  Future<void> _load({required bool renew}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repo = context.read<AppRepositories>().attendance;
      final b = renew ? await repo.renewBadge(widget.user.id) : await repo.badge(widget.user.id);
      if (mounted) setState(() => _badge = b);
    } catch (e) {
      if (mounted) setState(() => _error = 'Kartani olib bo‘lmadi: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _renew() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Yangi karta chiqarilsinmi?'),
        content: const Text('Eski karta darhol ishlamay qoladi. Karta yo‘qolgan yoki boshqa '
            'odam qo‘liga tushgan bo‘lsa shunday qiling.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Yo‘q')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yangi karta')),
        ],
      ),
    );
    if (ok == true) await _load(renew: true);
  }

  /// PDF shrifti lotin harflarini chiqaradi: o‘/g‘ belgilari oddiy apostrofga almashtiriladi
  String _ascii(String s) => s.replaceAll(RegExp('[‘’ʻʼ`´]'), "'");

  Future<void> _print() async {
    final b = _badge;
    if (b == null) return;
    final font = pw.Font.helveticaBold();
    final doc = pw.Document();
    // Bank kartasi o'lchami: 86 x 54 mm
    doc.addPage(pw.Page(
      pageFormat: const PdfPageFormat(86 * PdfPageFormat.mm, 54 * PdfPageFormat.mm),
      build: (_) => pw.Padding(
        padding: const pw.EdgeInsets.all(3 * PdfPageFormat.mm),
        child: pw.Row(children: [
          pw.BarcodeWidget(
            data: b.code,
            barcode: pw.Barcode.qrCode(),
            width: 44 * PdfPageFormat.mm,
            height: 44 * PdfPageFormat.mm,
          ),
          pw.SizedBox(width: 3 * PdfPageFormat.mm),
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              mainAxisAlignment: pw.MainAxisAlignment.center,
              children: [
                pw.Text(_ascii(Brand.upperName), style: pw.TextStyle(font: font, fontSize: 8)),
                pw.SizedBox(height: 4),
                pw.Text(_ascii(b.fullName), maxLines: 3, style: pw.TextStyle(font: font, fontSize: 11)),
                pw.SizedBox(height: 4),
                pw.Text(_ascii(widget.user.role.label),
                    style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey700)),
                pw.SizedBox(height: 6),
                pw.Text('Kirish / chiqish kartasi',
                    style: pw.TextStyle(font: font, fontSize: 7, color: PdfColors.grey600)),
              ],
            ),
          ),
        ]),
      ),
    ));
    await Printing.layoutPdf(
        onLayout: (_) async => doc.save(), name: 'Karta_${_ascii(b.fullName)}.pdf');
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                const Icon(Icons.badge_rounded),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Kirish / chiqish kartasi',
                      style: TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w900, color: context.inkColor)),
                ),
                IconButton(
                    tooltip: 'Yopish',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded)),
              ]),
              const SizedBox(height: 10),
              if (_busy)
                const Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator())
              else if (_error != null)
                Text(_error!, style: const TextStyle(color: Color(0xFFEF4444)))
              else if (_badge != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                      color: Colors.white, borderRadius: BorderRadius.circular(14)),
                  child: QrImageView(
                    key: const ValueKey('badge_qr'),
                    data: _badge!.code,
                    size: 220,
                    backgroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 10),
                Text(widget.user.fullName,
                    style: TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w900, color: context.inkColor)),
                Text(widget.user.role.label, style: TextStyle(color: context.mutedColor)),
                const SizedBox(height: 8),
                Text('Kartani faqat shu xodimga bering. Boshqa odam undan foydalansa, '
                    'u shu xodim nomidan kirib-chiqadi.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: context.mutedColor)),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const ValueKey('badge_renew'),
                      onPressed: _renew,
                      icon: const Icon(Icons.autorenew_rounded, size: 18),
                      label: const Text('Yangi karta'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey('badge_print'),
                      onPressed: _print,
                      icon: const Icon(Icons.print_rounded, size: 18),
                      label: const Text('Chop etish'),
                    ),
                  ),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
