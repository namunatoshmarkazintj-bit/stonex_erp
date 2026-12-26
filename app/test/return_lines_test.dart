import 'package:flutter_test/flutter_test.dart';
import 'package:stonex_erp/data/mock_repositories.dart';
import 'package:stonex_erp/domain/models.dart';

void main() {
  test('Bir mahsulot ikki qatorda: aynan tanlangan qator qaytariladi', () async {
    final s = MockStore();
    final salesRepo = MockSalesRepository(s);
    final prodRepo = MockProductRepository(s);
    final p = await prodRepo.create(
        const Product(id: 0, name: 'Ikki qatorli plitka', unit: 'm2', price: 100, costPrice: 50),
        initialStock: 50);

    final sale = await salesRepo.createSale(
      lines: [CartLine(p, quantity: 2), CartLine(p, quantity: 3)],
      paidAmount: 500,
    );
    expect(sale.items.length, 2);

    final updated = await salesRepo.returnSale(sale.id,
        items: [(productId: p.id, quantity: 3, line: 1)]);
    expect(updated.items[0].quantity, 2); // birinchi qator tegilmadi
    expect(updated.items[1].quantity, 0); // ikkinchi qator to'liq qaytdi
  });

  test('Topshirilmagan buyurtmani qaytarib bo‘lmaydi', () async {
    final s = MockStore();
    final salesRepo = MockSalesRepository(s);
    final prodRepo = MockProductRepository(s);
    final p = await prodRepo.create(
        const Product(id: 0, name: 'Buyurtma plitka', unit: 'm2', price: 100, costPrice: 50),
        initialStock: 50);
    final order = await salesRepo.createSale(
      lines: [CartLine(p, quantity: 5)],
      paidAmount: 100,
      status: 'order',
      customerName: 'Buyurtmachi',
      customerPhone: '+998900000001',
    );
    expect(
      () => salesRepo.returnSale(order.id, items: [(productId: p.id, quantity: 5, line: null)]),
      throwsA(isA<Exception>()),
    );
  });
}
