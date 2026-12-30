import 'package:flutter/material.dart';

import '../core/format.dart';
import '../domain/models.dart';

/// Miqdor kiritish birligi: asosiy (m², dona, kg ...), kafel/kerama granitda — dona va pachka ham.
class QtyUnit {
  final String code; // base | dona | pachka
  final String label;
  final double factor; // 1 shu birlik = factor x asosiy birlik
  const QtyUnit(this.code, this.label, this.factor);
}

String _baseLabel(String unit) => unit == 'm2' ? 'm²' : unit;

bool _isTileCategory(Product p) {
  final c = (p.category ?? '').trim().toLowerCase();
  return c == 'kafel' || c == 'kerama granit' || c.contains('keram') || c.contains('kafel');
}

/// Mahsulot uchun tanlash mumkin bo'lgan birliklar. Dona/pachka faqat kafel va kerama granitda
/// (m² da yuritiladigan, o'lchami/pachkasi ma'lum bo'lsa) — xomashyo va boshqalarda faqat o'z birligi.
List<QtyUnit> qtyUnitsFor(Product p) {
  final list = [QtyUnit('base', _baseLabel(p.unit), 1)];
  final isM2 = p.unit == 'm2' || p.unit == 'm²';
  if (isM2 && _isTileCategory(p)) {
    final dona = p.effectiveDonaM2;
    if (dona != null && dona > 0) list.add(QtyUnit('dona', 'dona', dona));
    // Pachka faqat pachka hajmi aniq kiritilgan bo'lsa (taxminiy hisob bilan qoldiq buzilmasin)
    final box = (p.boxM2 != null && p.boxM2! > 0)
        ? p.boxM2
        : ((dona != null && dona > 0 && p.boxPieces != null && p.boxPieces! > 0)
            ? dona * p.boxPieces!
            : null);
    if (box != null && box > 0) list.add(QtyUnit('pachka', 'pachka', box));
  }
  return list;
}

/// Kiritilgan miqdorni asosiy birlikka aylantiradi (3 xonagacha yaxlitlab)
double toBaseQty(double entered, QtyUnit unit) =>
    double.parse((entered * unit.factor).toStringAsFixed(3));

/// Miqdor maydonining o'ng tomonidagi ☰ tugma: birlikni tanlash
class QtyUnitMenu extends StatelessWidget {
  final List<QtyUnit> units;
  final QtyUnit selected;
  final ValueChanged<QtyUnit> onSelected;
  const QtyUnitMenu(
      {super.key, required this.units, required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<QtyUnit>(
      key: const ValueKey('qty_unit_menu'),
      tooltip: 'Miqdor turini tanlash',
      icon: const Icon(Icons.menu_rounded),
      enabled: units.length > 1,
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 320),
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final u in units)
          PopupMenuItem<QtyUnit>(
            value: u,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(u.code == selected.code ? Icons.radio_button_checked : Icons.radio_button_off,
                  size: 18),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  u.code == 'base'
                      ? u.label
                      : '${u.label}  (1 = ${qty(u.factor)} ${units.first.label})',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ]),
          ),
      ],
    );
  }
}
