import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:stonex_erp/core/brand.dart';
import 'package:stonex_erp/core/config.dart';
import 'package:stonex_erp/data/local_printer_store.dart';
import 'package:stonex_erp/domain/models.dart';
import 'package:stonex_erp/ui/receipt_dialog.dart';

void main() {
  group('Xprinter XP-80 va drayver parametrlari asosida chek chop etish testi', () {
    final testSale = SaleResult(
      id: 63,
      items: const [
        SaleItemRecord(
          productId: 1,
          productName: 'TAMRANO1 [1-sort]',
          quantity: 36.0,
          unitPrice: 125000,
          lineTotal: 4500000,
        ),
        SaleItemRecord(
          productId: 2,
          productName: 'benfix kley (bezsvet) [bezsvet-sort]',
          quantity: 2.0,
          unitPrice: 50000,
          lineTotal: 100000,
        ),
        SaleItemRecord(
          productId: 3,
          productName: 'ANGREN 1906 [1-sort]',
          quantity: 3.1,
          unitPrice: 76000,
          lineTotal: 235620,
        ),
        SaleItemRecord(
          productId: 4,
          productName: 'angola xitoy (1) [1-sort]',
          quantity: 17.3,
          unitPrice: 195000,
          lineTotal: 3369600,
        ),
      ],
      total: 8205220,
      paid: 8205220,
      debt: 0,
      paymentMethod: 'cash',
      cashierName: 'Jamoldinov Zoyirjon',
      customerName: 'Chakana xaridor',
      currencyRate: 11972,
      createdAt: DateTime(2026, 11, 20, 11, 11),
    );

    test('1. Drayver 78.0 mm qog\'oz qaytarganda (New paper 78.0 x 296.9 mm)', () async {
      const driverFormat = PdfPageFormat(
        78.0 * PdfPageFormat.mm,
        296.9 * PdfPageFormat.mm,
        marginLeft: 0,
        marginRight: 0,
      );

      final bytes = await ReceiptDialogTestHelper.buildPdfBytes(testSale, driverFormat);
      expect(bytes, isNotNull);
      expect(bytes.length, greaterThan(1000));
    });

    test('2. Drayver 80.0 mm qog\'oz qaytarganda (Standart 80mm roll)', () async {
      const driverFormat = PdfPageFormat(
        80.0 * PdfPageFormat.mm,
        297.0 * PdfPageFormat.mm,
        marginLeft: 0,
        marginRight: 0,
      );

      final bytes = await ReceiptDialogTestHelper.buildPdfBytes(testSale, driverFormat);
      expect(bytes, isNotNull);
      expect(bytes.length, greaterThan(1000));
    });

    test('3. Drayver 58.0 mm qog\'oz qaytarganda', () async {
      const driverFormat = PdfPageFormat(
        58.0 * PdfPageFormat.mm,
        210.0 * PdfPageFormat.mm,
        marginLeft: 0,
        marginRight: 0,
      );

      final bytes = await ReceiptDialogTestHelper.buildPdfBytes(testSale, driverFormat);
      expect(bytes, isNotNull);
      expect(bytes.length, greaterThan(1000));
    });

    test('4. Assimetrik drayver chegaralari (marginLeft=0, marginRight=8mm) xatosiz ishlaydi', () async {
      const driverFormat = PdfPageFormat(
        80.0 * PdfPageFormat.mm,
        297.0 * PdfPageFormat.mm,
        marginLeft: 0,
        marginRight: 8.0 * PdfPageFormat.mm,
      );

      final bytes = await ReceiptDialogTestHelper.buildPdfBytes(testSale, driverFormat);
      expect(bytes.length, greaterThan(1000));
    });

    test('5. Topshirish sanasi matn, HTML va UI da faqat bir marta chiqadi', () async {
      final orderSale = SaleResult(
        id: 77,
        items: const [
          SaleItemRecord(
            productId: 1,
            productName: 'Қора Kafel 60×60 <1-sort>',
            quantity: 10.0,
            unitPrice: 100000,
            lineTotal: 1000000,
          ),
        ],
        total: 1000000,
        paid: 400000,
        debt: 600000,
        paymentMethod: 'cash',
        cashierName: 'Kassir',
        customerName: 'Ali & Vali',
        note: '[Topshirish sanasi: 20.12.2026] [Topshirish turi: Yetkazib berish]',
        createdAt: DateTime(2026, 12, 13, 12, 0),
      );

      final plain = ReceiptDialogTestHelper.buildPlainText(orderSale);
      expect('Chiqarish sanasi'.allMatches(plain).length, 1);
      expect('Olib ketish'.allMatches(plain).length, 0);
      expect(plain, contains('Qora Kafel 60x60'));
      expect(plain, contains(CompanyInfo.name.toUpperCase().replaceAll('—', '-')));

      final html = ReceiptDialogTestHelper.buildHtml(orderSale);
      expect('Chiqarish sanasi'.allMatches(html).length, 1);
      expect('Olib ketish'.allMatches(html).length, 0);
      expect(html, contains(CompanyInfo.name.replaceAll('—', '-')));
      expect(html, contains('Ali &amp; Vali'));
      expect(html, contains('Qora Kafel 60x60 &lt;1-sort&gt;'));
    });

    testWidgets('6. ReceiptDialog widgetida nasiya + topshirish sanasi takrorlanmaydi', (tester) async {
      final orderSale = SaleResult(
        id: 78,
        items: const [
          SaleItemRecord(
            productId: 1,
            productName: 'Kafel 60×60',
            quantity: 5.0,
            unitPrice: 100000,
            lineTotal: 500000,
          ),
        ],
        total: 500000,
        paid: 200000,
        debt: 300000,
        paymentMethod: 'cash',
        cashierName: 'Kassir',
        customerName: 'Sardor',
        note: '[Topshirish sanasi: 21.12.2026] [Topshirish turi: Olib ketish]',
        createdAt: DateTime(2026, 12, 13, 12, 0),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiptDialog(sale: orderSale),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Olib ketish sanasi:'), findsOneWidget);
      expect(find.text('21.12.2026'), findsOneWidget);
    });

    test('7. LocalPrinterStore.savePrinter qog\'oz kengligini (58mm) saqlab qoladi', () {
      LocalPrinterStore.savePaperWidth(58);
      LocalPrinterStore.savePrinter('printer://xp58', 'Xprinter XP-58');
      expect(LocalPrinterStore.getSavedPaperWidth(), 58);
      LocalPrinterStore.clearPrinter();
    });
  });

  test('Dollar chekda faqat brend ruxsat bersa chiqadi (Kafel: chiqmaydi)', () {
    final sale = SaleResult(
      id: 90,
      items: const [
        SaleItemRecord(
            productId: 1, productName: 'Kafel', quantity: 2, unitPrice: 125000, lineTotal: 250000),
      ],
      total: 250000,
      paid: 250000,
      debt: 0,
      paymentMethod: 'cash',
      currencyRate: 12500,
      paidUzs: 125000,
      paidUsd: 10,
    );
    final plain = ReceiptDialogTestHelper.buildPlainText(sale);
    final html = ReceiptDialogTestHelper.buildHtml(sale);
    final hasUsd = Brand.receiptShowsUsd ? isTrue : isFalse;
    expect(plain.contains('USD'), hasUsd);
    expect(plain.contains('Kurs'), hasUsd);
    expect(html.contains('USD'), hasUsd);
    expect(plain, contains('250 000'));
  });
}
