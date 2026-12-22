import 'package:flutter_test/flutter_test.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/ui/debts_screen.dart';

SaleResult _sale(int id, double debt, String? due) => SaleResult(
      id: id,
      items: const [],
      total: 100000,
      paid: 100000 - debt,
      debt: debt,
      paymentMethod: 'naqd',
      note: due == null ? null : '[Nasiya muddati: $due]',
      createdAt: DateTime(2026, 12, 1),
    );

void main() {
  final now = DateTime(2026, 12, 22, 15, 30);
  test('Nasiya muddati toifalari: o‘tgan, bugun, ertaga, keyinroq, muddatsiz', () {
    expect(debtDueKind(_sale(1, 5000, '20.12.2026'), now: now), 'overdue');
    expect(debtDueKind(_sale(2, 5000, '21.12.2026'), now: now), 'overdue');
    expect(debtDueKind(_sale(3, 5000, '22.12.2026'), now: now), 'today');
    expect(debtDueKind(_sale(4, 5000, '23.12.2026'), now: now), 'tomorrow');
    expect(debtDueKind(_sale(5, 5000, '25.12.2026'), now: now), 'later');
    expect(debtDueKind(_sale(6, 5000, null), now: now), isNull);
    // Qarzi to'langan chek hech qaysi toifaga kirmaydi
    expect(debtDueKind(_sale(7, 0, '20.12.2026'), now: now), isNull);
  });
}
