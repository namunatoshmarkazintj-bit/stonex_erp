import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stonex_erp/ui/stock_audit_dialog.dart';

void main() {
  testWidgets('Kirim-chiqim tekshiruvi: farqlar va mahsulotlar ko‘rinadi', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<dynamic> load() async => {
          'summary': {
            'mahsulotlar': 2, 'qoldiq_farqi': 1, 'chek_farqi': 1, 'egasiz_harakat': 0,
            'shubhali_xarid': 1, 'manfiy_qoldiq': 0, 'hammasi_togri': false,
          },
          'sale_mismatch': [
            {'sale_id': 12, 'status': 'completed', 'product_id': 1, 'name': 'Krea 044', 'unit': 'm2',
             'chekda': '20', 'ombordan_chiqqan': '0', 'kutilgan': '20', 'date': '2026-12-20T10:00:00'}
          ],
          'suspicious_purchases': [
            {'movement_id': 5, 'name': 'Kley', 'qty': '5', 'unit': 'dona', 'supplier': 'Toshkent',
             'date': '2026-12-21T10:00:00', 'sabab': 'xarid narxi kiritilmagan'}
          ],
          'orphan_movements': [],
          'negative_stock': [],
          'stock_mismatch': [],
          'products': [
            {'product_id': 1, 'name': 'Krea 044', 'unit': 'm2', 'kirim': '110', 'chiqim': '20',
             'hisoblangan': '90', 'qoldiq': '70', 'farq': '-20', 'turlar': {'Xarid': '100'}},
            {'product_id': 2, 'name': 'Kley', 'unit': 'dona', 'kirim': '5', 'chiqim': '0',
             'hisoblangan': '5', 'qoldiq': '5', 'farq': '0', 'turlar': {'Xarid': '5'}},
          ],
        };
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StockAuditDialog(load: load))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Farqlar topildi'), findsOneWidget);
    expect(find.text('Chek #12 — Krea 044'), findsOneWidget);
    expect(find.text('xarid narxi kiritilmagan'), findsOneWidget);
    // Faqat farqi borlar: Krea bor, Kley yo'q
    expect(find.text('qoldiq 70 m2'), findsOneWidget);
    expect(find.text('qoldiq 5 dona'), findsNothing);
    await tester.tap(find.text('Faqat farqi borlar'));
    await tester.pumpAndSettle();
    expect(find.text('qoldiq 5 dona'), findsOneWidget);
  });
}
