import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/config.dart';
import '../core/format.dart';
import '../core/qr_svg.dart';
import '../core/theme.dart';
import '../data/local_printer_store.dart';
import '../data/raw_pos_printer.dart';
import '../data/repositories.dart';
import '../domain/models.dart';
import 'common.dart';
import 'receipt_html_printer.dart';
import 'brand_receipt_logo.dart';
import 'return_product_dialog.dart';
import '../core/brand.dart';

String _cleanAscii(String? text) {
  if (text == null || text.isEmpty) return '';
  var s = text
      .replaceAll('oʻ', "o'")
      .replaceAll('Oʻ', "O'")
      .replaceAll('oʼ', "o'")
      .replaceAll('Oʼ', "O'")
      .replaceAll('o‘', "o'")
      .replaceAll('O‘', "O'")
      .replaceAll('o’', "o'")
      .replaceAll('O’', "O'")
      .replaceAll('o`', "o'")
      .replaceAll('O`', "O'")
      .replaceAll('o´', "o'")
      .replaceAll('O´', "O'")
      .replaceAll('gʻ', "g'")
      .replaceAll('Gʻ', "G'")
      .replaceAll('gʼ', "g'")
      .replaceAll('Gʼ', "G'")
      .replaceAll('g‘', "g'")
      .replaceAll('G‘', "G'")
      .replaceAll('g’', "g'")
      .replaceAll('G’', "G'")
      .replaceAll('g`', "g'")
      .replaceAll('G`', "G'");

  // Belgilash va modifikatorli urg'ularni to'g'ri o' va g' ga o'tkazish
  s = s.replaceAll(RegExp(r'[oO][\u0300-\u0315\u0358]'), "o'");
  s = s.replaceAll(RegExp(r'[gG][\u0300-\u0315\u0358]'), "g'");

  // Barcha turdagi apostroflarni standart bitta oddiy (') ga keltirish
  s = s.replaceAll(RegExp(r'[\u2018\u2019\u02BB\u02BC\u02BD\u02BE\u02BF\u201B\u2032\u2035\u00B4\u0060]'), "'");
  s = s.replaceAll(RegExp(r'[\u201C\u201D\u00AB\u00BB]'), '"');
  s = s.replaceAll(RegExp(r'[\u2013\u2014]'), '-');
  s = s.replaceAll(RegExp(r'[\u2022\u00B7\u2219]'), ' | ');
  s = s.replaceAll(RegExp(r'[\u25CF\u25AA]'), '-');

  s = s
      .replaceAll('×', 'x')
      .replaceAll('Қ', 'Q')
      .replaceAll('қ', 'q')
      .replaceAll('№', 'No.')
      .replaceAll('²', '2')
      .replaceAll('³', '3')
      .replaceAll('€', 'EUR')
      .replaceAll('£', 'GBP')
      .replaceAll('¢', 'c')
      .replaceAll('Ў', "O'")
      .replaceAll('ў', "o'")
      .replaceAll('Ғ', "G'")
      .replaceAll('ғ', "g'")
      .replaceAll('Ш', "Sh")
      .replaceAll('ш', "sh")
      .replaceAll('Ч', "Ch")
      .replaceAll('ч', "ch")
      .replaceAll('Ю', "Yu")
      .replaceAll('ю', "yu")
      .replaceAll('Я', "Ya")
      .replaceAll('я', "ya")
      .replaceAll('Ё', "Yo")
      .replaceAll('ё', "yo")
      .replaceAll('Ц', "Ts")
      .replaceAll('ц', "ts")
      .replaceAll('А', "A")
      .replaceAll('а', "a")
      .replaceAll('Б', "B")
      .replaceAll('б', "b")
      .replaceAll('В', "V")
      .replaceAll('в', "v")
      .replaceAll('Г', "G")
      .replaceAll('г', "g")
      .replaceAll('Д', "D")
      .replaceAll('д', "d")
      .replaceAll('Е', "E")
      .replaceAll('е', "e")
      .replaceAll('Ж', "J")
      .replaceAll('ж', "j")
      .replaceAll('З', "Z")
      .replaceAll('з', "z")
      .replaceAll('И', "I")
      .replaceAll('и', "i")
      .replaceAll('Й', "Y")
      .replaceAll('й', "y")
      .replaceAll('К', "K")
      .replaceAll('к', "k")
      .replaceAll('Л', "L")
      .replaceAll('л', "l")
      .replaceAll('М', "M")
      .replaceAll('м', "m")
      .replaceAll('Н', "N")
      .replaceAll('н', "n")
      .replaceAll('О', "O")
      .replaceAll('о', "o")
      .replaceAll('П', "P")
      .replaceAll('п', "p")
      .replaceAll('Р', "R")
      .replaceAll('р', "r")
      .replaceAll('С', "S")
      .replaceAll('с', "s")
      .replaceAll('Т', "T")
      .replaceAll('т', "t")
      .replaceAll('У', "U")
      .replaceAll('у', "u")
      .replaceAll('Ф', "F")
      .replaceAll('ф', "f")
      .replaceAll('Х', "X")
      .replaceAll('х', "x")
      .replaceAll('Ҳ', "H")
      .replaceAll('ҳ', "h")
      .replaceAll('Ъ', "'")
      .replaceAll('ъ', "'")
      .replaceAll('Ь', "")
      .replaceAll('ь', "")
      .replaceAll('Э', "E")
      .replaceAll('э', "e")
      .replaceAll('Ы', "I")
      .replaceAll('ы', "i");
  s = s.replaceAll(RegExp(r'[\u0300-\u036F]'), '');
  return s.replaceAll(RegExp(r'[^\x20-\x7E\r\n\t]'), ' ');
}

bool isReceiptQr(String code) {
  final c = code.trim().toUpperCase();
  return c.startsWith('KAFEL-') ||
      c.startsWith('NTJ-') ||
      c.startsWith('NTM-CHEK-') ||
      c.startsWith('NTM-SALE-') ||
      c.startsWith('STONEX-CHEK-') ||
      c.startsWith('STONEX-SALE-') ||
      c.startsWith('CHEK-#') ||
      c.startsWith('CHEK-') ||
      c.startsWith('SALE-#') ||
      RegExp(r'#\d+').hasMatch(c);
}

int? extractSaleId(String code) {
  final reg = RegExp(r'#(\d+)');
  final match = reg.firstMatch(code);
  if (match != null) {
    return int.tryParse(match.group(1)!);
  }
  final digits = code.replaceAll(RegExp(r'[^0-9]'), '');
  return int.tryParse(digits);
}

class ReceiptDialogTestHelper {
  static Future<Uint8List> buildPdfBytes(SaleResult sale, PdfPageFormat driverFormat) {
    return _ReceiptDialogState().buildPdfBytesForTest(sale, driverFormat);
  }

  static String buildPlainText(SaleResult sale) =>
      _ReceiptDialogState()._buildPlainText(sale);

  static String buildHtml(SaleResult sale, {bool is58mm = false}) =>
      _ReceiptDialogState()._buildReceiptHtml(sale, is58mm);
}

class ReceiptDialog extends StatefulWidget {
  const ReceiptDialog({super.key, required this.sale});

  final SaleResult sale;

  static Future<void> show(BuildContext context, SaleResult sale) {
    return showDialog<void>(
      context: context,
      builder: (_) => ReceiptDialog(sale: sale),
    );
  }

  @override
  State<ReceiptDialog> createState() => _ReceiptDialogState();
}

class _ReceiptDialogState extends State<ReceiptDialog> {
  final GlobalKey _receiptKey = GlobalKey();
  bool _isPrinting = false;
  bool _isCapturing = false;
  Map<int, Product> _productsById = {};

  @override
  void initState() {
    super.initState();
    _loadProducts();
  }

  Future<void> _loadProducts() async {
    try {
      final prods = await context.read<AppRepositories>().products.list();
      if (!mounted) return;
      setState(() {
        _productsById = {for (final p in prods) p.id: p};
      });
    } catch (_) {}
  }

  String _productCode(SaleItemRecord item) {
    final p = _productsById[item.productId];
    if (p == null) return '';
    return p.sku.isNotEmpty ? p.sku : p.qrCode;
  }

  String _itemTitle(SaleItemRecord item) {
    final code = _productCode(item);
    if (code.isNotEmpty && !item.productName.contains(code)) {
      return '${item.productName} [$code]';
    }
    return item.productName;
  }

  String _buildPlainText([SaleResult? overrideSale]) {
    final sale = overrideSale ?? widget.sale;
    final is80 = LocalPrinterStore.getSavedPaperWidth() >= 80;
    final cols = is80 ? 48 : 32;
    final dividerDbl = '=' * cols;
    final dividerSgl = '-' * cols;

    String center(String text) {
      if (text.length >= cols) return text;
      final pad = (cols - text.length) ~/ 2;
      return ' ' * pad + text;
    }

    final sb = StringBuffer();
    sb.writeln(dividerDbl);
    sb.writeln(center(_cleanAscii(CompanyInfo.name)));
    sb.writeln(center(_cleanAscii(CompanyInfo.businessType)));
    sb.writeln(center(_cleanAscii('Manzil: ${CompanyInfo.address}')));
    for (final phone in CompanyInfo.phones) {
      sb.writeln(center(_cleanAscii('Tel: $phone')));
    }
    sb.writeln(dividerDbl);
    sb.writeln('Chek No   : #${sale.id.toString().padLeft(6, '0')}');
    final String pMethodLabel = (sale.paymentMethod == 'karta' || sale.paymentMethod == 'card')
        ? 'Karta'
        : (sale.paymentMethod == 'bank' || sale.paymentMethod == 'transfer'
            ? (sale.bankAccount != null && sale.bankAccount!.isNotEmpty
                ? 'Bank (${_cleanAscii(sale.bankAccount!)})'
                : 'Bank hisobi')
            : 'Naqd');
    sb.writeln('Sana      : ${formatDateTime(sale.createdAt ?? DateTime.now())}');
    sb.writeln('Sotuvchi  : ${_cleanAscii(sale.cashierName ?? 'Kassir')}');
    sb.writeln('To\'lov    : $pMethodLabel');
    sb.writeln(
        'Xaridor   : ${_cleanAscii(sale.customerName?.isNotEmpty == true ? sale.customerName : 'Chakana xaridor')}');
    if (sale.customerPhone?.isNotEmpty == true) {
      sb.writeln('Tel       : ${sale.customerPhone}');
    }
    sb.writeln(dividerSgl);
    if (is80) {
      sb.writeln('Nomi                          Miqdor       Summa');
    } else {
      sb.writeln('Nomi            Miqdor      Jami');
    }
    sb.writeln(dividerSgl);
    final nameMax = is80 ? 28 : 14;
    final qtyMax = is80 ? 7 : 6;
    for (final it in sale.items) {
      final cleanName = _cleanAscii(it.productName);
      final code = _cleanAscii(_productCode(it));
      final name = cleanName.length > nameMax
          ? '${cleanName.substring(0, nameMax - 2)}..'
          : cleanName.padRight(nameMax);
      final qStr = qty(it.quantity).padLeft(qtyMax);
      final total = money(it.lineTotal);
      if (is80) {
        final totalStr = total.padLeft(cols - nameMax - qtyMax - 2);
        sb.writeln('$name  $qStr$totalStr');
      } else {
        final totalStr = total.padLeft(cols - nameMax - qtyMax - 1);
        sb.writeln('$name $qStr$totalStr');
      }
      if (code.isNotEmpty) {
        sb.writeln('  Kod: $code');
      }
    }
    sb.writeln(dividerDbl);
    if (sale.discountText != null) {
      sb.writeln('Chegirma       : -${sale.discountText!}');
    }
    if (Brand.receiptShowsUsd &&
        sale.currencyRate != null &&
        sale.currencyRate! > 0) {
      final rate = sale.currencyRate!;
      final totalUsd = sale.total / rate;
      sb.writeln('JAMI (So\'m)    : ${money(sale.total)}');
      sb.writeln('JAMI (\$ USD)   : ${moneyUsd(totalUsd)}');
      sb.writeln('Kurs (\$1 =)    : ${money(rate)}');
    } else {
      sb.writeln('JAMI SUMMA     : ${money(sale.total)}');
    }
    sb.writeln('To\'landi       : ${money(sale.paid)} ($pMethodLabel)');
    if (Brand.receiptShowsUsd && sale.paidUsd != null && sale.paidUsd! > 0) {
      sb.writeln(
          'To\'lov tafsili : ${money(sale.paidUzs ?? 0)} + ${moneyUsd(sale.paidUsd!)}');
    }
    if (sale.debt > 0.005) {
      sb.writeln('Qoldiq nasiya  : ${money(sale.debt)}');
      if (sale.debtDueDate != null) {
        sb.writeln('Nasiya muddati : ${formatDate(sale.debtDueDate!)}');
      }
    }
    if (sale.orderDeliveryDate != null) {
      sb.writeln(
          '${sale.orderDeliveryType == 'Yetkazib berish' ? 'Chiqarish sanasi' : 'Olib ketish'} : ${formatDate(sale.orderDeliveryDate!)}');
    }
    sb.writeln(dividerSgl);
    sb.writeln(
        'Qaytarish muddati: ${sale.returnDays} kun (${formatDate(sale.returnDeadline)} gacha)');
    sb.writeln('(Mahsulot butun va chek taqdim etilganda)');
    sb.writeln('(Kesilgan va ishlov berilgan mahsulotlar qaytarib olinmaydi)');
    sb.writeln(dividerDbl);
    sb.writeln(center('Xaridingiz uchun tashakkur!'));
    sb.writeln(dividerDbl);
    return sb.toString();
  }

  Future<Uint8List?> _captureReceiptPng() async {
    try {
      final boundary = _receiptKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  Future<void> _viewReceiptImage(BuildContext context) async {
    setState(() => _isCapturing = true);
    final bytes = await _captureReceiptPng();
    if (!mounted) return;
    setState(() => _isCapturing = false);

    if (bytes == null) {
      showMessage(context, 'Chek rasmini hosil qilib bo‘lmadi', error: true);
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              constraints: const BoxConstraints(maxWidth: 420, maxHeight: 600),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: const [
                  BoxShadow(
                      color: Colors.black38,
                      blurRadius: 20,
                      offset: Offset(0, 8)),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SingleChildScrollView(
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: () {
                    _copyToClipboard(context);
                    Navigator.pop(ctx);
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.neonLime,
                    foregroundColor: AppColors.ink,
                  ),
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('Matnni nusxalash'),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white24,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Yopish'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _escapeHtml(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  String _buildReceiptHtml(SaleResult sale, bool is58mm) {
    final companyName = _escapeHtml(_cleanAscii(CompanyInfo.name));
    final businessType = _escapeHtml(_cleanAscii(CompanyInfo.businessType));
    final address = _escapeHtml(_cleanAscii(CompanyInfo.address));
    final phones = _escapeHtml(_cleanAscii(CompanyInfo.phonesInline));
    final cashier = _escapeHtml(_cleanAscii(sale.cashierName ?? 'Kassir'));
    final customer = _escapeHtml(_cleanAscii(sale.customerName?.isNotEmpty == true
        ? sale.customerName
        : 'Chakana xaridor'));
    final customerPhone = _escapeHtml(_cleanAscii(sale.customerPhone));
    final widthCss = is58mm ? '54mm' : '74mm';
    final pageSize = is58mm ? '58mm auto' : '80mm auto';
    final fontSize = is58mm ? '11px' : '12.5px';
    final titleSize = is58mm ? '14px' : '16px';
    final qrData = '${Brand.receiptQrPrefix}-CHEK-#${sale.id}-${sale.total.round()}UZS';
    final qrSvgTag = generateQrSvg(qrData, size: is58mm ? 95 : 120);

    final itemsHtml = StringBuffer();
    for (final item in sale.items) {
      final name = _escapeHtml(_cleanAscii(item.productName));
      final code = _escapeHtml(_cleanAscii(_productCode(item)));
      final codeHtml = code.isNotEmpty
          ? '<br><span style="font-size: 10px; font-weight: 600;">Kod: $code</span>'
          : '';
      final qtyStr = qty(item.quantity);
      final total = _cleanAscii(money(item.lineTotal));
      itemsHtml.writeln('''
        <tr>
          <td style="text-align: left; padding: 2px 0; color: #000000; font-weight: 700;">$name$codeHtml</td>
          <td style="text-align: center; padding: 2px 0; color: #000000; font-weight: 700;">$qtyStr</td>
          <td style="text-align: right; padding: 2px 0; color: #000000; font-weight: 800;">$total</td>
        </tr>
      ''');
    }

    String usdHtml = '';
    if (Brand.receiptShowsUsd &&
        sale.currencyRate != null &&
        sale.currencyRate! > 0) {
      final totalUsd = _cleanAscii(moneyUsd(sale.total / sale.currencyRate!));
      final rate = _cleanAscii(money(sale.currencyRate!));
      usdHtml = '''
        <div style="display: flex; justify-content: space-between; font-size: ${is58mm ? '11px' : '12px'}; color: #000000; font-weight: bold;">
          <span>USD (\$):</span>
          <span>$totalUsd</span>
        </div>
        <div style="display: flex; justify-content: space-between; font-size: ${is58mm ? '10px' : '11px'}; color: #000000; font-weight: bold;">
          <span>Kurs (\$1 =):</span>
          <span>$rate</span>
        </div>
      ''';
    }

    String debtHtml = '';
    if (sale.debt > 0.005) {
      final dueStr = sale.debtDueDate != null
          ? '<div style="font-size: ${is58mm ? '9.5px' : '11px'}; color: #000000; font-weight: bold; margin-top: 2px;">Nasiya qaytarish sanasi: ${formatDate(sale.debtDueDate!)}</div>'
          : '';
      debtHtml = '''
        <div class="flex-row bold" style="color: #000000; margin-top: 2px;">
          <span>Qarz (Nasiya):</span>
          <span>${_cleanAscii(money(sale.debt))}</span>
        </div>
        $dueStr
      ''';
    }
    if (sale.orderDeliveryDate != null) {
      final delLabel = sale.orderDeliveryType == 'Yetkazib berish'
          ? 'Chiqarish sanasi:'
          : 'Olib ketish sanasi:';
      debtHtml += '<div style="font-size: ${is58mm ? '9.5px' : '11px'}; color: #000000; font-weight: bold; margin-top: 2px;">$delLabel ${formatDate(sale.orderDeliveryDate!)}</div>';
    }

    final String paymentLabel;
    final pm = (sale.paymentMethod ?? 'cash').toLowerCase();
    if (pm == 'karta' || pm == 'card') {
      paymentLabel = 'Karta';
    } else if (pm == 'bank' || pm == 'transfer') {
      paymentLabel = sale.bankAccount != null && sale.bankAccount!.isNotEmpty
          ? 'Bank (${sale.bankAccount})'
          : 'Bank hisob raqami';
    } else {
      paymentLabel = 'Naqd';
    }

    return '''
<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8">
  <title>Chek #${sale.id}</title>
  <style>
    @page {
      size: $pageSize;
      margin: 0;
    }
    @media print {
      html, body {
        width: $widthCss;
        margin: 0 auto;
        padding: 2mm 3mm;
      }
      .no-print { display: none !important; }
    }
    body {
      font-family: 'Courier New', Courier, 'Lucida Console', monospace;
      font-size: $fontSize;
      font-weight: 800;
      line-height: 1.32;
      letter-spacing: 0px;
      color: #000000;
      background: #fff;
      width: $widthCss;
      margin: 0 auto;
      padding: 2mm 3mm;
      box-sizing: border-box;
      -webkit-print-color-adjust: exact;
      print-color-adjust: exact;
    }
    .text-center { text-align: center; color: #000000; }
    .text-left { text-align: left; color: #000000; }
    .text-right { text-align: right; color: #000000; }
    .bold { font-weight: 900; color: #000000; }
    .dashed { border-top: 1.5px dashed #000000; margin: 5px 0; }
    .double-line { border-top: 1.5px solid #000000; border-bottom: 1.5px solid #000000; height: 2px; margin: 5px 0; }
    .flex-row { display: flex; justify-content: space-between; margin-bottom: 2px; color: #000000; }
    table { width: 100%; border-collapse: collapse; font-size: $fontSize; font-family: inherit; color: #000000; }
    svg, .qr-svg { margin: 0 auto !important; display: block !important; text-align: center !important; }
  </style>
</head>
<body>
  <div style="text-align: center; margin: 0 auto 6px auto;">
    <img src="data:image/png;base64,${BrandReceiptLogo.base64PngWhite}" style="width: ${is58mm ? Brand.receiptLogoHtml58 : Brand.receiptLogoHtml80}px; height: auto; display: block; margin: 0 auto;" alt="${BrandReceiptLogo.alt}" />
  </div>
  <div class="text-center bold" style="font-size: $titleSize;">$companyName</div>
  <div class="text-center bold" style="font-size: ${is58mm ? '8.5px' : '9.5px'};">$businessType</div>
  <div class="text-center bold" style="font-size: ${is58mm ? '8.5px' : '10px'};">Manzil: $address</div>
  <div class="text-center bold" style="font-size: ${is58mm ? '8.5px' : '10px'};">Tel: $phones</div>

  <div class="double-line"></div>

  <div class="flex-row">
    <span class="bold">Chek No        : #${sale.id.toString().padLeft(6, '0')}</span>
    <span class="bold">${formatDateTime(sale.createdAt ?? DateTime.now())}</span>
  </div>
  <div class="flex-row">
    <span class="bold">Sotuvchi       : $cashier</span>
    <span class="bold">To'lov: $paymentLabel</span>
  </div>
  <div class="text-left" style="margin-bottom: 2px; font-weight: bold;">
    <span class="bold">Xaridor       :</span> $customer ${customerPhone.isNotEmpty ? "($customerPhone)" : ''}
  </div>

  <div class="dashed"></div>

  <table>
    <thead>
      <tr style="border-bottom: 1.5px dashed #000000;">
        <th style="text-align: left; padding-bottom: 3px; font-weight: 900;">Nomi</th>
        <th style="text-align: center; padding-bottom: 3px; font-weight: 900;">Miqdor</th>
        <th style="text-align: right; padding-bottom: 3px; font-weight: 900;">Summa</th>
      </tr>
    </thead>
    <tbody>
      $itemsHtml
    </tbody>
  </table>

  <div class="dashed"></div>

  ${sale.discountText != null ? '''
  <div class="flex-row bold" style="font-size: ${is58mm ? '10px' : '12px'}; margin-bottom: 2px;">
    <span>Chegirma:</span>
    <span>-${_cleanAscii(sale.discountText!)}</span>
  </div>
  ''' : ''}

  <div class="flex-row bold" style="font-size: ${is58mm ? '13px' : '15px'}; font-weight: 900;">
    <span>JAMI:</span>
    <span>${_cleanAscii(money(sale.total))}</span>
  </div>

  $usdHtml

  <div class="flex-row bold">
    <span>To'landi:</span>
    <span class="bold">${_cleanAscii(money(sale.paid))}</span>
  </div>

  $debtHtml

  <div class="dashed"></div>

  <div class="text-center bold" style="font-size: ${is58mm ? '9px' : '10.5px'}; margin-top: 4px; font-weight: 900;">
    Qaytarish muddati: ${sale.returnDays} kun (${formatDate(sale.returnDeadline)} gacha)
  </div>
  <div class="text-center bold" style="font-size: ${is58mm ? '8px' : '9.5px'}; color: #000000;">
    (Mahsulot butun va chek taqdim etilganda)
  </div>
  <div class="text-center bold" style="font-size: ${is58mm ? '8px' : '9.5px'}; color: #000000; margin-top: 2px;">
    (Kesilgan va ishlov berilgan mahsulotlar qaytarib olinmaydi)
  </div>

  <div style="width: 100%; text-align: center; margin: 6px auto; display: flex; justify-content: center; align-items: center;">
    <center>
      $qrSvgTag
    </center>
  </div>

  <div class="text-center" style="margin-top: 6px; font-size: ${is58mm ? '10px' : '11.5px'}; color: #000000;">
    <div class="bold" style="font-weight: 900;">Xaridingiz uchun tashakkur!</div>
  </div>

  <!-- Avto-kesgich (Cutter) uchun bo'sh joy -->
  <div style="height: 18mm;"></div>
</body>
</html>
''';
  }

  Future<Uint8List> buildPdfBytesForTest(SaleResult sale, PdfPageFormat driverFormat) {
    return _buildReceiptPdfBytes(sale, driverFormat);
  }

  Future<Uint8List> _buildReceiptPdfBytes(
      SaleResult sale, PdfPageFormat driverFormat) async {
    final doc = pw.Document();
    // HelveticaBold — zamonaviy Korzinka/supermarket kassa cheklaridagi kabi to'q,
    // serifsiz va qalin shrift (termal printerda maksimal kontrastli qora chiqadi).
    final font = pw.Font.helveticaBold();
    final fontBold = pw.Font.helveticaBold();

    final is58mm = LocalPrinterStore.getSavedPaperWidth() <= 58;

    final rawWidth = driverFormat.width;
    final rawAvailable = driverFormat.availableWidth;

    // 1. Qog'oz kengligini TO'G'RIDAN-TO'G'RI DRAYVERDAN olish:
    // Xprinter XP-80 drayverida qog'oz o'lchami "New paper (78.0 mm x 296.9 mm)" yoki "80 mm" bo'ladi.
    // Agar drayver haqiqiy POS o'lchamini (65mm dan 85mm gacha) qaytarsa, qat'iy drayvernikini olamiz!
    final double targetPaperWidth;
    if (rawWidth >= 65 * PdfPageFormat.mm && rawWidth <= 85 * PdfPageFormat.mm) {
      targetPaperWidth = rawWidth; // Drayverdagi haqiqiy qog'oz kengligi (78.0mm yoki 80.0mm)
    } else if (rawWidth >= 45 * PdfPageFormat.mm && rawWidth < 65 * PdfPageFormat.mm) {
      targetPaperWidth = rawWidth; // 58mm printer drayveri
    } else {
      targetPaperWidth = (is58mm ? 58.0 : 78.0) * PdfPageFormat.mm;
    }

    // 2. Printerning haqiqiy fizik termal bosish kengligi (Printable Area):
    // Xprinter XP-80 apparat termal bosish kallagi (printhead) = 72.0 mm (576 nuqta @ 203 DPI).
    // Drayver bergan availableWidth 60mm dan 73mm gacha bo'lsa, drayverning o'z printable kengligidan foydalanamiz:
    final double targetPrintableWidth;
    if (rawAvailable >= 60 * PdfPageFormat.mm && rawAvailable <= 72.5 * PdfPageFormat.mm) {
      targetPrintableWidth = rawAvailable;
    } else {
      targetPrintableWidth = (is58mm ? 48.0 : 70.0) * PdfPageFormat.mm;
    }

    // 3. Simmetrik markazlashtirish (Korzinka va zamonaviy supermarketlar standarti):
    // Qog'oz bilan bosish maydoni orasidagi farq chap va o'ng tomonga teng (50/50) taqsimlanadi.
    // Masalan 78mm da: chapdan 3mm, o'rtada 72mm chek, o'ngdan 3mm.
    // 80mm da: chapdan 4mm, o'rtada 72mm chek, o'ngdan 4mm.
    // Chek qog'ozning qoq o'rtasida simmetrik, toza va professional bo'lib chiqadi!
    final double remainingMargin = targetPaperWidth - targetPrintableWidth;
    final double sideMargin = remainingMargin > 0
        ? remainingMargin / 2.0
        : (is58mm ? 1.0 : 2.0) * PdfPageFormat.mm;

    final double effMarginLeft = sideMargin;
    final double effMarginRight = sideMargin;
    final double effMarginTop = 2.0 * PdfPageFormat.mm;
    final double effMarginBottom = 2.0 * PdfPageFormat.mm;

    // Faol kontent kengligi: drayverning printable kengligi bo'yicha
    final double maxContentWidth = targetPrintableWidth;

    final String paymentLabel;
    final pm = (sale.paymentMethod ?? 'cash').toLowerCase();
    if (pm == 'karta' || pm == 'card') {
      paymentLabel = 'Karta';
    } else if (pm == 'bank' || pm == 'transfer') {
      paymentLabel = sale.bankAccount != null && sale.bankAccount!.isNotEmpty
          ? 'Bank (${sale.bankAccount})'
          : 'Bank hisob raqami';
    } else {
      paymentLabel = 'Naqd';
    }

    final double fontSizeBase = is58mm ? 6.5 : 8.0;
    final double fontSizeHeader = is58mm ? 8.5 : 11.0;
    final double colQtyWidth = is58mm ? 26 : 34;
    final double colSumWidth = is58mm ? 54 : 72;

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(
          targetPaperWidth,
          double.infinity,
          marginLeft: effMarginLeft,
          marginRight: effMarginRight,
          marginTop: effMarginTop,
          marginBottom: effMarginBottom,
        ),
        build: (pw.Context ctx) {
          return pw.Center(
            child: pw.ConstrainedBox(
              constraints: pw.BoxConstraints(maxWidth: maxContentWidth),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                mainAxisSize: pw.MainAxisSize.min,
              children: [
                // 1. Logotip
                pw.Center(
                  child: pw.Image(
                    pw.MemoryImage(BrandReceiptLogo.bytesWhite),
                    width: is58mm ? Brand.receiptLogoPdf58 : Brand.receiptLogoPdf80,
                    fit: pw.BoxFit.contain,
                  ),
                ),
                pw.SizedBox(height: 3),

                // 2. Korxona nomi
                pw.Text(
                  Brand.upperName,
                  style: pw.TextStyle(
                    font: fontBold,
                    fontSize: fontSizeHeader,
                    color: PdfColors.black,
                  ),
                  textAlign: pw.TextAlign.center,
                ),
                pw.SizedBox(height: 1),

                // 3. Korxona yo'nalishi, manzili va telefon raqamlari
                pw.Text(
                  _cleanAscii(CompanyInfo.businessType),
                  style: pw.TextStyle(
                    font: font,
                    fontSize: is58mm ? 6.0 : 7.2,
                    color: PdfColors.black,
                  ),
                  textAlign: pw.TextAlign.center,
                ),
                pw.SizedBox(height: 1),
                pw.Text(
                  _cleanAscii('Manzil: ${CompanyInfo.address}'),
                  style: pw.TextStyle(font: font, fontSize: is58mm ? 6.2 : 7.5),
                  textAlign: pw.TextAlign.center,
                ),
                pw.Text(
                  _cleanAscii('Tel: ${CompanyInfo.phonesInline}'),
                  style: pw.TextStyle(font: font, fontSize: is58mm ? 6.2 : 7.5),
                  textAlign: pw.TextAlign.center,
                ),
                pw.SizedBox(height: 3),
                pw.Divider(borderStyle: pw.BorderStyle.dashed, color: PdfColors.black, thickness: 1.0),
                pw.SizedBox(height: 2),

                // 4. Chek raqami va sana-vaqt
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      _cleanAscii('Chek No: #${sale.id.toString().padLeft(6, '0')}'),
                      style: pw.TextStyle(font: fontBold, fontSize: fontSizeBase),
                    ),
                    pw.Text(
                      formatDateTime(sale.createdAt ?? DateTime.now()),
                      style: pw.TextStyle(font: font, fontSize: fontSizeBase),
                    ),
                  ],
                ),
                pw.SizedBox(height: 2),

                // 5. Sotuvchi va to'lov turi
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Expanded(
                      child: pw.Text(
                        _cleanAscii('Sotuvchi: ${sale.cashierName ?? 'Kassir'}'),
                        style: pw.TextStyle(font: font, fontSize: fontSizeBase),
                      ),
                    ),
                    pw.SizedBox(width: 4),
                    pw.Text(
                      _cleanAscii("To'lov: $paymentLabel"),
                      style: pw.TextStyle(font: font, fontSize: fontSizeBase),
                    ),
                  ],
                ),
                if (sale.customerName?.isNotEmpty == true) ...[
                  pw.SizedBox(height: 2),
                  pw.Align(
                    alignment: pw.Alignment.centerLeft,
                    child: pw.Text(
                      _cleanAscii('Xaridor: ${sale.customerName} ${sale.customerPhone ?? ''}'),
                      style: pw.TextStyle(font: fontBold, fontSize: fontSizeBase),
                    ),
                  ),
                ],
                pw.SizedBox(height: 4),
                pw.Divider(borderStyle: pw.BorderStyle.dashed, color: PdfColors.black, thickness: 1),
                pw.SizedBox(height: 3),

                // 6. Mahsulotlar jadvali sarlavhasi
                pw.Row(
                  children: [
                    pw.Expanded(
                      child: pw.Text(
                        'Mahsulot',
                        style: pw.TextStyle(font: fontBold, fontSize: fontSizeBase),
                      ),
                    ),
                    pw.Container(
                      width: colQtyWidth,
                      alignment: pw.Alignment.centerRight,
                      child: pw.Text(
                        'Miqdor',
                        style: pw.TextStyle(font: fontBold, fontSize: fontSizeBase),
                      ),
                    ),
                    pw.Container(
                      width: colSumWidth,
                      alignment: pw.Alignment.centerRight,
                      child: pw.Text(
                        'Summa',
                        style: pw.TextStyle(font: fontBold, fontSize: fontSizeBase),
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 2),
                pw.Divider(color: PdfColors.black, thickness: 0.8),
                pw.SizedBox(height: 2),

                // 7. Mahsulotlar ro'yxati
                for (final item in sale.items) ...[
                  pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(vertical: 2.0),
                    child: pw.Row(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Expanded(
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(
                                _cleanAscii(item.productName),
                                style: pw.TextStyle(font: fontBold, fontSize: fontSizeBase),
                              ),
                              if (_productCode(item).isNotEmpty)
                                pw.Text(
                                  _cleanAscii('Kod: ${_productCode(item)}'),
                                  style: pw.TextStyle(
                                    font: fontBold,
                                    fontSize: is58mm ? 5.8 : 7.0,
                                    color: PdfColors.black,
                                  ),
                                ),
                              pw.Text(
                                _cleanAscii('${money(item.unitPrice)} / birlik'),
                                style: pw.TextStyle(
                                  font: font,
                                  fontSize: is58mm ? 5.6 : 6.8,
                                  color: PdfColors.black,
                                ),
                              ),
                            ],
                          ),
                        ),
                        pw.Container(
                          width: colQtyWidth,
                          alignment: pw.Alignment.topRight,
                          child: pw.Text(
                            qty(item.quantity),
                            style: pw.TextStyle(font: fontBold, fontSize: fontSizeBase),
                          ),
                        ),
                        pw.Container(
                          width: colSumWidth,
                          alignment: pw.Alignment.topRight,
                          child: pw.Text(
                            _cleanAscii(money(item.lineTotal)),
                            style: pw.TextStyle(font: fontBold, fontSize: fontSizeBase),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                pw.SizedBox(height: 3),
                pw.Divider(borderStyle: pw.BorderStyle.dashed, color: PdfColors.black, thickness: 1),
                pw.SizedBox(height: 3),

                // 8. Chegirma va JAMI summasi
                if (sale.discountText != null) ...[
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Chegirma:',
                          style: pw.TextStyle(font: fontBold, fontSize: is58mm ? 7.5 : 8.8)),
                      pw.Text('-${_cleanAscii(sale.discountText!)}',
                          style: pw.TextStyle(font: fontBold, fontSize: is58mm ? 7.5 : 8.8)),
                    ],
                  ),
                  pw.SizedBox(height: 2),
                ],
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('JAMI:',
                        style: pw.TextStyle(font: fontBold, fontSize: is58mm ? 9.5 : 11.5)),
                    pw.Text(_cleanAscii(money(sale.total)),
                        style: pw.TextStyle(font: fontBold, fontSize: is58mm ? 9.5 : 11.5)),
                  ],
                ),

                // 9. USD ekvivalenti va valyuta kursi (faqat dollar ishlatadigan brendda)
                if (Brand.receiptShowsUsd &&
                    sale.currencyRate != null &&
                    sale.currencyRate! > 0) ...[
                  pw.SizedBox(height: 1),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('USD (\$):',
                          style: pw.TextStyle(font: fontBold, fontSize: is58mm ? 7.5 : 8.8)),
                      pw.Text(_cleanAscii(moneyUsd(sale.total / sale.currencyRate!)),
                          style: pw.TextStyle(font: fontBold, fontSize: is58mm ? 7.5 : 8.8)),
                    ],
                  ),
                  pw.SizedBox(height: 1),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Kurs (\$1 =):',
                          style: pw.TextStyle(font: fontBold, fontSize: is58mm ? 6.5 : 7.8)),
                      pw.Text(_cleanAscii(money(sale.currencyRate!)),
                          style: pw.TextStyle(font: fontBold, fontSize: is58mm ? 6.5 : 7.8)),
                    ],
                  ),
                ],
                pw.SizedBox(height: 2),

                // 10. To'langan summa va qarz
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text("To'landi:",
                        style: pw.TextStyle(font: fontBold, fontSize: is58mm ? 7.5 : 8.8)),
                    pw.Text(_cleanAscii(money(sale.paid)),
                        style: pw.TextStyle(font: fontBold, fontSize: is58mm ? 7.5 : 8.8)),
                  ],
                ),
                if (sale.debt > 0.005) ...[
                  pw.SizedBox(height: 2),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Qarz (Nasiya):',
                          style: pw.TextStyle(
                              font: fontBold,
                              fontSize: is58mm ? 7.5 : 8.8,
                              color: PdfColors.black)),
                      pw.Text(_cleanAscii(money(sale.debt)),
                          style: pw.TextStyle(
                              font: fontBold,
                              fontSize: is58mm ? 7.5 : 8.8,
                              color: PdfColors.black)),
                    ],
                  ),
                  if (sale.debtDueDate != null) ...[
                    pw.SizedBox(height: 1),
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text('Nasiya qaytarish sanasi:',
                            style: pw.TextStyle(
                                font: fontBold,
                                fontSize: is58mm ? 6.5 : 7.5,
                                color: PdfColors.black)),
                        pw.Text(formatDate(sale.debtDueDate!),
                            style: pw.TextStyle(
                                font: fontBold,
                                fontSize: is58mm ? 6.5 : 7.5,
                                color: PdfColors.black)),
                      ],
                    ),
                  ],
                ],
                if (sale.orderDeliveryDate != null) ...[
                  pw.SizedBox(height: 1),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                          sale.orderDeliveryType == 'Yetkazib berish'
                              ? 'Chiqarish sanasi:'
                              : 'Olib ketish sanasi:',
                          style: pw.TextStyle(
                              font: fontBold,
                              fontSize: is58mm ? 6.5 : 7.5,
                              color: PdfColors.black)),
                      pw.Text(formatDate(sale.orderDeliveryDate!),
                          style: pw.TextStyle(
                              font: fontBold,
                              fontSize: is58mm ? 6.5 : 7.5,
                              color: PdfColors.black)),
                    ],
                  ),
                ],
                pw.SizedBox(height: 5),

                // 11. Qaytarish shartlari
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(vertical: 2.5, horizontal: 4),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.black, width: 0.8),
                    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(3)),
                  ),
                  child: pw.Column(
                    children: [
                      pw.Text(
                        _cleanAscii(
                            'Qaytarish muddati: ${sale.returnDays} kun (${formatDate(sale.returnDeadline)} gacha)'),
                        style: pw.TextStyle(font: fontBold, fontSize: is58mm ? 6.2 : 7.5),
                        textAlign: pw.TextAlign.center,
                      ),
                      pw.SizedBox(height: 1),
                      pw.Text(
                        _cleanAscii('(Mahsulot butun va chek taqdim etilganda)'),
                        style: pw.TextStyle(
                            font: fontBold,
                            fontSize: is58mm ? 5.5 : 6.5,
                            color: PdfColors.black),
                        textAlign: pw.TextAlign.center,
                      ),
                      pw.SizedBox(height: 1),
                      pw.Text(
                        _cleanAscii('(Kesilgan va ishlov berilgan mahsulotlar qaytarib olinmaydi)'),
                        style: pw.TextStyle(
                            font: fontBold,
                            fontSize: is58mm ? 5.2 : 6.3,
                            color: PdfColors.black),
                        textAlign: pw.TextAlign.center,
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(height: 5),

                // 12. QR-kod
                pw.Center(
                  child: pw.BarcodeWidget(
                    data: '${Brand.receiptQrPrefix}-CHEK-#${sale.id}-${sale.total.round()}UZS',
                    barcode: pw.Barcode.qrCode(),
                    color: PdfColors.black,
                    width: is58mm ? 42 : 54,
                    height: is58mm ? 42 : 54,
                  ),
                ),
                pw.SizedBox(height: 4),

                // 13. Xaridingiz uchun tashakkur yozuvi
                pw.Text('Xaridingiz uchun tashakkur!',
                    style: pw.TextStyle(font: fontBold, fontSize: is58mm ? 7 : 8.5),
                    textAlign: pw.TextAlign.center),

                // Kesish pichog'i uchun bo'sh joy
                pw.SizedBox(height: 20 * PdfPageFormat.mm),
              ],
            ),
          ),
          );
        },
      ),
    );

    return doc.save();
  }

  Future<void> _printPdf(BuildContext context,
      {bool forcePickPrinter = false, bool forcePdf = false}) async {
    final sale = widget.sale;
    setState(() => _isPrinting = true);

    try {
      final paperWidthMm = LocalPrinterStore.getSavedPaperWidth();
      final is58mm = paperWidthMm <= 58;

      // Web muhitida birinchi navbatda Brauzer HTML chop etish ishlatiladi (drayversiz ham toza monospaced chiqadi)
      if (kIsWeb && !forcePickPrinter && !forcePdf) {
        final ok =
            await printReceiptViaWebHtml(_buildReceiptHtml(sale, is58mm));
        if (ok) {
          if (mounted) {
            showMessage(
                context, '✓ Brauzer chop etish oynasi ochildi (Oddiy shrift)');
          }
          return;
        }
      }

      // 80mm kassa qog'ozi uchun markazlashtirilgan format (Korzinka / supermarket standarti):
      final defaultRollFormat = PdfPageFormat(
        (is58mm ? 58.0 : 80.0) * PdfPageFormat.mm,
        double.infinity,
        marginLeft: (is58mm ? 2.0 : 4.0) * PdfPageFormat.mm,
        marginRight: (is58mm ? 2.0 : 4.0) * PdfPageFormat.mm,
        marginTop: 2.0 * PdfPageFormat.mm,
        marginBottom: 2.0 * PdfPageFormat.mm,
      );

      // Web muhitida Printing.layoutPdf orqali chiqariladi
      if (kIsWeb) {
        await Printing.layoutPdf(
          onLayout: (format) => _buildReceiptPdfBytes(sale, format),
          format: defaultRollFormat,
          usePrinterSettings: true,
          name: 'Chek_${sale.id}.pdf',
        );
        return;
      }

      // Windows desktop muhiti uchun printerni aqlli avtomatik qidirish va eslab qolish:
      final savedUrl = LocalPrinterStore.getSavedPrinterUrl();
      final savedName = LocalPrinterStore.getSavedPrinterName();
      Printer? targetPrinter;

      List<Printer> printers = [];
      try {
        printers = _withoutXprinter(await Printing.listPrinters());
      } catch (_) {}

      if (!forcePickPrinter && printers.isNotEmpty) {
        // 1. Avval saqlangan URL bo'yicha:
        if (savedUrl != null && savedUrl.isNotEmpty) {
          targetPrinter = printers.where((p) => p.url == savedUrl).firstOrNull;
        }
        // 2. Agar USB port qayta ulanganda URL o'zgarsa, saqlangan NOMI (masalan "Xprinter XP-80") bo'yicha:
        if (targetPrinter == null && savedName != null && savedName.isNotEmpty) {
          targetPrinter = printers.where((p) => p.name.trim().toLowerCase() == savedName.trim().toLowerCase()).firstOrNull;
        }
        // 3. Tizimdagi termal printerni avtomatik aniqlash (Xprinter / XP-80 / POS-80):
        targetPrinter ??= printers.where((p) {
          final n = p.name.toLowerCase();
          return n.contains('xprinter') ||
              n.contains('xp-80') ||
              n.contains('xp80') ||
              n.contains('pos-80') ||
              n.contains('pos80') ||
              n.contains('thermal');
        }).firstOrNull;
        // 4. Tizimdagi standart (default) printer:
        targetPrinter ??= printers.where((p) => p.isDefault).firstOrNull;

        // Topilgan printerni doimiy xotiraga saqlab qo'yamiz (har safar so'ramasligi uchun):
        if (targetPrinter != null) {
          LocalPrinterStore.savePrinter(targetPrinter.url, targetPrinter.name, 80);
        }
      }

      // Agar foydalanuvchi printerni qo'lda almashtirmoqchi bo'lsa (sozlash tugmasi bosilganda):
      if (forcePickPrinter) {
        if (!mounted) return;
        targetPrinter = await _showPrinterPickerDialog(context);
        if (targetPrinter == null) return;
      }

      if (targetPrinter != null &&
          !forcePdf &&
          Brand.rawPosReceipt &&
          RawPosPrinter.isSupported) {
        // Windows: chek printer drayverisiz, to'g'ridan-to'g'ri ESC/POS buyruqlari
        // bilan yuboriladi (drayver yozuvlarni buzmasligi va ish qotib qolmasligi uchun).
        await _printRawPos(sale, targetPrinter.name, is58mm);
        if (mounted) {
          showMessage(context, '✓ "${targetPrinter.name}" printeriga chop etildi');
        }
      } else if (targetPrinter != null) {
        // Printer drayver sozlamalarini (usePrinterSettings: true) olgan holda to'g'ridan-to'g'ri chop etish:
        try {
          final success = await Printing.directPrintPdf(
            printer: targetPrinter,
            usePrinterSettings: true,
            format: defaultRollFormat,
            dynamicLayout: true,
            onLayout: (format) => _buildReceiptPdfBytes(sale, format),
            name: 'Chek_${sale.id}.pdf',
          );
          if (!success) {
            await Printing.layoutPdf(
              usePrinterSettings: true,
              format: defaultRollFormat,
              dynamicLayout: true,
              onLayout: (format) => _buildReceiptPdfBytes(sale, format),
              name: 'Chek_${sale.id}.pdf',
            );
          }
        } catch (_) {
          await Printing.layoutPdf(
            usePrinterSettings: true,
            format: defaultRollFormat,
            dynamicLayout: true,
            onLayout: (format) => _buildReceiptPdfBytes(sale, format),
            name: 'Chek_${sale.id}.pdf',
          );
        }
        if (mounted) {
          showMessage(
              context, '✓ "${targetPrinter.name}" printeriga drayver sozlamalari asosida chop etildi');
        }
      } else {
        // Agar printer topilmasa, tizim dialogi
        await Printing.layoutPdf(
          usePrinterSettings: true,
          format: defaultRollFormat,
          dynamicLayout: true,
          onLayout: (format) => _buildReceiptPdfBytes(sale, format),
          name: 'Chek_${sale.id}.pdf',
        );
      }
    } on MissingPluginException {
      // Dastur hot-reload bo'lganda native plugin ulanmagan bo'lsa
      if (context.mounted) {
        _showPluginNotice(context);
      }
    } catch (e) {
      if (context.mounted) {
        if (e.toString().contains('MissingPluginException') ||
            e.toString().contains('net.nfet.printing')) {
          _showPluginNotice(context);
        } else {
          showMessage(context, 'Chop etishda xatolik: $e', error: true);
        }
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  /// RAW chek chiqaradigan brendda (Kafel) shu kompyuterdagi boshqa do'konning
  /// Xprinter printerlari ro'yxatga chiqmaydi; qolgan brendlarda hammasi ko'rinadi.
  static List<Printer> _withoutXprinter(List<Printer> list) =>
      !Brand.rawPosReceipt ? list : list.where((p) {
        final n = p.name.toLowerCase();
        return !n.contains('xprinter') && !n.contains('xp-80') && !n.contains('xp80');
      }).toList();

  /// Chekni printer kallagi kengligidagi rasmga aylantirib, drayversiz yuboradi.
  /// 80 mm printer: kallak 72 mm (576 nuqta), 58 mm printer: 48 mm (384 nuqta).
  ///
  /// MUHIM — CHOP ETISH TARTIBINI O'ZGARTIRMANG (2026-12-13 da POS-80 da sinalgan):
  /// Windows'da chek faqat shu yo'l bilan chiqadi: PDF -> 203 DPI rasm -> ESC/POS
  /// "GS v 0" -> RAW (raw_pos_printer.dart). Printing.directPrintPdf / Xprinter
  /// drayveri orqali yuborilsa, ish qotib qoladi yoki yozuvlar buziladi.
  /// Chekdagi yozuvlar, shriftlar va qatorlarni _buildReceiptPdfBytes ichida
  /// bemalol o'zgartirish mumkin — bu funksiya va raw_pos_printer.dart esa o'zgarmasin.
  Future<void> _printRawPos(
      SaleResult sale, String printerName, bool is58mm) async {
    const mm = PdfPageFormat.mm;
    final headMm = is58mm ? 48.0 : 72.0;
    final format = PdfPageFormat(
      (headMm + 4) * mm,
      double.infinity,
      marginLeft: 2 * mm,
      marginRight: 2 * mm,
      marginTop: 2 * mm,
      marginBottom: 2 * mm,
    );
    final pdf = await _buildReceiptPdfBytes(sale, format);
    // 203 DPI = termal printerning o'z aniqligi (1 mm = 8 nuqta)
    final page = await Printing.raster(pdf, dpi: 203.2, pages: [0]).first;
    await RawPosPrinter.printRaster(
      printerName: printerName,
      rgba: page.pixels,
      width: page.width,
      height: page.height,
      headDots: is58mm ? 384 : 576,
      docName: 'Chek_${sale.id}',
    );
  }

  void _showPluginNotice(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.dialogBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.info_outline_rounded,
                color: AppColors.warning, size: 24),
            SizedBox(width: 10),
            Text('Printer Ulanishi',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          ],
        ),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Yangi "printing" moduli qo‘shilgani sababli, Windows/Android printer drayverini to‘liq ulash uchun ilovani bir marta o‘chirib qayta yoqish (restart) lozim.',
              style: TextStyle(fontSize: 13, height: 1.4),
            ),
            SizedBox(height: 10),
            Text(
              'Hozir esa chek rasmini to‘liq ko‘rishingiz, nusxa olishingiz yoki mijozga Telegram orqali yuborishingiz mumkin!',
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.green),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Yopish'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _viewReceiptImage(context);
            },
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.neonLime,
              foregroundColor: AppColors.ink,
            ),
            icon: const Icon(Icons.image_rounded, size: 16),
            label: const Text('Chek Rasmini Ko‘rish'),
          ),
        ],
      ),
    );
  }

  Future<Printer?> _showPrinterPickerDialog(BuildContext context) async {
    List<Printer> printers = [];
    if (!kIsWeb) {
      try {
        printers = _withoutXprinter(await Printing.listPrinters());
      } catch (_) {}
    }

    if (!context.mounted) return null;

    bool remember = true;
    Printer? selected;
    int currentWidth = LocalPrinterStore.getSavedPaperWidth();

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: context.dialogBg,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.print_rounded,
                    color: Color(0xFF10B981), size: 22),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text('Chek printerini tanlang',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Qog'oz lentasi kengligini tanlash
                Container(
                  padding: const EdgeInsets.all(10),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Qog‘oz lentasi o‘lchami:',
                        style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF475569)),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: const Text('58 mm (Xprinter)'),
                              selected: currentWidth == 58,
                              selectedColor: const Color(0xFF10B981)
                                  .withValues(alpha: 0.2),
                              labelStyle: TextStyle(
                                fontSize: 11,
                                fontWeight: currentWidth == 58
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                color: currentWidth == 58
                                    ? const Color(0xFF047857)
                                    : Colors.black87,
                              ),
                              onSelected: (val) {
                                if (val) {
                                  setDlgState(() => currentWidth = 58);
                                  LocalPrinterStore.savePaperWidth(58);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: const Text('80 mm (Katta)'),
                              selected: currentWidth == 80,
                              selectedColor: const Color(0xFF10B981)
                                  .withValues(alpha: 0.2),
                              labelStyle: TextStyle(
                                fontSize: 11,
                                fontWeight: currentWidth == 80
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                color: currentWidth == 80
                                    ? const Color(0xFF047857)
                                    : Colors.black87,
                              ),
                              onSelected: (val) {
                                if (val) {
                                  setDlgState(() => currentWidth = 80);
                                  LocalPrinterStore.savePaperWidth(80);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (printers.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'Tizimda ulangan printer topilmadi. Tizim oynasi orqali chop etishingiz mumkin.',
                      style:
                          TextStyle(fontSize: 13, color: Colors.grey.shade600),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: printers.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (ctx, idx) {
                        final p = printers[idx];
                        final isSaved =
                            p.url == LocalPrinterStore.getSavedPrinterUrl();
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          leading: Icon(
                            p.isDefault
                                ? Icons.star_rounded
                                : Icons.print_outlined,
                            color: isSaved
                                ? const Color(0xFF10B981)
                                : (p.isDefault
                                    ? const Color(0xFFF59E0B)
                                    : Colors.grey.shade700),
                          ),
                          title: Text(
                            p.name,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight:
                                  isSaved ? FontWeight.w800 : FontWeight.w600,
                              color: isSaved ? const Color(0xFF10B981) : null,
                            ),
                          ),
                          subtitle: Text(
                            p.isDefault
                                ? 'Standart printer'
                                : (p.model ?? 'Ulangan printer'),
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: isSaved
                              ? Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF10B981)
                                        .withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text('Doimiy',
                                      style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF10B981))),
                                )
                              : null,
                          onTap: () {
                            selected = p;
                            if (remember) {
                              LocalPrinterStore.savePrinter(
                                  p.url, p.name, currentWidth);
                              if (mounted) setState(() {});
                            }
                            Navigator.pop(ctx);
                          },
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: remember,
                  activeColor: const Color(0xFF10B981),
                  title: const Text(
                    'Har doim shu printerdan foydalanish (Eslab qolish)',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  onChanged: (v) => setDlgState(() => remember = v ?? true),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('Tizim oynasi orqali chop etish',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  onPressed: () {
                    selected = null;
                    Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Bekor qilish'),
            ),
          ],
        ),
      ),
    );

    return selected;
  }

  void _copyToClipboard(BuildContext context) {
    final text = _buildPlainText();
    Clipboard.setData(ClipboardData(text: text));
    showMessage(
        context, 'Chek matni nusxalandi (Telegram yoki SMS uchun tayyor)');
  }

  @override
  Widget build(BuildContext context) {
    final sale = widget.sale;
    final pm = (sale.paymentMethod ?? 'cash').toLowerCase();
    final pLabel = (pm == 'karta' || pm == 'card')
        ? 'Karta'
        : ((pm == 'bank' || pm == 'transfer')
            ? (sale.bankAccount != null && sale.bankAccount!.isNotEmpty ? 'Bank (${sale.bankAccount})' : 'Bank hisob')
            : 'Naqd');
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 430, maxHeight: 750),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFFFBFBFB),
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.35),
                  blurRadius: 30,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Top header with close button
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: const BoxDecoration(
                    color: Color(0xFF1E242B),
                    borderRadius:
                        BorderRadius.vertical(top: Radius.circular(20)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: AppColors.neonLime.withOpacity(0.2),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.receipt_long_rounded,
                                color: AppColors.neonLime, size: 18),
                          ),
                          const SizedBox(width: 10),
                          const Text(
                            'Kassa Cheki',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded,
                            color: Colors.white70),
                        tooltip: 'Yopish',
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),

                // Printable paper receipt body wrapped in RepaintBoundary for image capture
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: RepaintBoundary(
                      key: _receiptKey,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 20),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.04),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Brand Logo
                            Center(
                              child: Image.memory(
                                BrandReceiptLogo.bytes,
                                width: 118,
                                fit: BoxFit.contain,
                                filterQuality: FilterQuality.medium,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Center(
                              child: Text(
                                CompanyInfo.name,
                                style: const TextStyle(
                                  fontFamily: 'Courier',
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.black,
                                  letterSpacing: 0.3,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Center(
                              child: Text(
                                'Manzil: ${CompanyInfo.address}',
                                style: const TextStyle(
                                  fontFamily: 'Courier',
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.black,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Center(
                              child: Text(
                                'Tel: ${CompanyInfo.phonesFormatted}',
                                style: const TextStyle(
                                  fontFamily: 'Courier',
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.black,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                            const SizedBox(height: 12),
                            _dashedLine(),
                            const SizedBox(height: 10),

                            // Chek no & date
                            _receiptRow(
                              'Chek raqami:',
                              '#${sale.id.toString().padLeft(6, '0')}',
                              isBold: true,
                            ),
                            const SizedBox(height: 4),
                            _receiptRow(
                              'Sana va vaqt:',
                              formatDateTime(sale.createdAt ?? DateTime.now()),
                              isBold: true,
                            ),
                            const SizedBox(height: 4),
                            _receiptRow(
                              'Sotuvchi (Kassir):',
                              sale.cashierName ?? 'Kassir',
                              isBold: true,
                            ),
                            const SizedBox(height: 4),
                            _receiptRow(
                              'Xaridor:',
                              sale.customerName?.isNotEmpty == true
                                  ? sale.customerName!
                                  : 'Chakana xaridor',
                              isBold: true,
                            ),
                            if (sale.customerPhone?.isNotEmpty == true) ...[
                              const SizedBox(height: 4),
                              _receiptRow('Telefon:', sale.customerPhone!, isBold: true),
                            ],
                            if (sale.customerPassport?.isNotEmpty == true) ...[
                              const SizedBox(height: 4),
                              _receiptRow('Pasport:', sale.customerPassport!, isBold: true),
                            ],

                            const SizedBox(height: 12),
                            _dashedLine(),
                            const SizedBox(height: 10),

                            // Table header
                            const Row(
                              children: [
                                Expanded(
                                  flex: 5,
                                  child: Text('Mahsulot',
                                      style: TextStyle(
                                          fontFamily: 'Courier',
                                          fontSize: 12,
                                          fontWeight: FontWeight.w900,
                                          color: Colors.black)),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Text('Miqdor',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          fontFamily: 'Courier',
                                          fontSize: 12,
                                          fontWeight: FontWeight.w900,
                                          color: Colors.black)),
                                ),
                                Expanded(
                                  flex: 4,
                                  child: Text('Summa',
                                      textAlign: TextAlign.right,
                                      style: TextStyle(
                                          fontFamily: 'Courier',
                                          fontSize: 12,
                                          fontWeight: FontWeight.w900,
                                          color: Colors.black)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            const Divider(height: 1, color: Colors.black, thickness: 1.2),
                            const SizedBox(height: 6),

                            // Items
                            for (final item in sale.items) ...[
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 3),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      flex: 5,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.productName,
                                            style: const TextStyle(
                                              fontFamily: 'Courier',
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                              color: Colors.black,
                                            ),
                                          ),
                                          if (_productCode(item).isNotEmpty)
                                            Text(
                                              'Kod: ${_productCode(item)}',
                                              style: const TextStyle(
                                                fontFamily: 'Courier',
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: Colors.black87,
                                              ),
                                            ),
                                          Text(
                                            '${money(item.unitPrice)} / birlik',
                                            style: const TextStyle(
                                              fontFamily: 'Courier',
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.black,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Expanded(
                                      flex: 2,
                                      child: Text(
                                        qty(item.quantity),
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontFamily: 'Courier',
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.black,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      flex: 4,
                                      child: Text(
                                        money(item.lineTotal),
                                        textAlign: TextAlign.right,
                                        style: const TextStyle(
                                          fontFamily: 'Courier',
                                          fontSize: 12,
                                          fontWeight: FontWeight.w900,
                                          color: Colors.black,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],

                            const SizedBox(height: 10),
                            _dashedLine(),
                            const SizedBox(height: 10),

                            // Totals
                            if (sale.discountText != null) ...[
                              _receiptRow(
                                'Chegirma:',
                                '-${sale.discountText!}',
                                isBold: true,
                                fontSize: 13,
                                valueColor: const Color(0xFFDC2626),
                              ),
                              const SizedBox(height: 3),
                            ],
                            _receiptRow(
                              'JAMI:',
                              money(sale.total),
                              isBold: true,
                              fontSize: 15,
                              valueColor: Colors.black,
                            ),
                            const SizedBox(height: 5),
                            _receiptRow(
                              'To‘landi ($pLabel):',
                              money(sale.paid),
                              fontSize: 13,
                              isBold: true,
                              valueColor: Colors.black,
                            ),
                            if (sale.debt > 0.005) ...[
                              const SizedBox(height: 5),
                              _receiptRow(
                                'Qoldiq nasiya:',
                                money(sale.debt),
                                isBold: true,
                                fontSize: 13,
                                valueColor: Colors.black,
                              ),
                              if (sale.debtDueDate != null) ...[
                                const SizedBox(height: 3),
                                _receiptRow(
                                  'Nasiya qaytarish sanasi:',
                                  formatDate(sale.debtDueDate!),
                                  isBold: true,
                                  fontSize: 12,
                                  valueColor: Colors.black,
                                ),
                              ],
                            ],
                            if (sale.orderDeliveryDate != null) ...[
                              const SizedBox(height: 4),
                              _receiptRow(
                                sale.orderDeliveryType == 'Yetkazib berish'
                                    ? 'Chiqarish sanasi:'
                                    : 'Olib ketish sanasi:',
                                formatDate(sale.orderDeliveryDate!),
                                isBold: true,
                                fontSize: 12,
                                valueColor: const Color(0xFF2563EB),
                              ),
                            ],

                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                border:
                                    Border.all(color: Colors.black, width: 1.2),
                              ),
                              child: Column(
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const Icon(
                                          Icons.assignment_return_outlined,
                                          size: 13,
                                          color: Colors.black),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: Text(
                                          'Qaytarish muddati: ${sale.returnDays} kun (${formatDate(sale.returnDeadline)} gacha)',
                                          style: const TextStyle(
                                            fontFamily: 'Courier',
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w900,
                                            color: Colors.black,
                                          ),
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  const Text(
                                    '(Mahsulot butun va chek taqdim etilganda)',
                                    style: TextStyle(
                                      fontFamily: 'Courier',
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.black,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 2),
                                  const Text(
                                    '(Kesilgan va ishlov berilgan mahsulotlar qaytarib olinmaydi)',
                                    style: TextStyle(
                                      fontFamily: 'Courier',
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.black,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),

                            const SizedBox(height: 14),
                            Center(
                              child: SizedBox(
                                width: 85,
                                height: 85,
                                child: QrImageView(
                                  data:
                                      '${Brand.receiptQrPrefix}-CHEK-#${sale.id}-${sale.total.round()}UZS',
                                  version: QrVersions.auto,
                                  size: 85.0,
                                  eyeStyle: const QrEyeStyle(
                                    eyeShape: QrEyeShape.square,
                                    color: Colors.black,
                                  ),
                                  dataModuleStyle: const QrDataModuleStyle(
                                    dataModuleShape: QrDataModuleShape.square,
                                    color: Colors.black,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            const Center(
                              child: Text(
                                'Xaridingiz uchun tashakkur!',
                                style: TextStyle(
                                  fontFamily: 'Courier',
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.black,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Bottom action buttons
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF1F5F9),
                    borderRadius:
                        BorderRadius.vertical(bottom: Radius.circular(20)),
                  ),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _copyToClipboard(context),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF1E293B),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        icon: const Icon(Icons.copy_rounded, size: 15),
                        label: const Text(
                          'Nusxa olish',
                          style: TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _isCapturing
                            ? null
                            : () => _viewReceiptImage(context),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF1E293B),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        icon: const Icon(Icons.image_rounded, size: 15),
                        label: const Text(
                          'Chek Rasmi',
                          style: TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                      ),
                      Builder(
                        builder: (ctx) {
                          final savedPrinterName =
                              LocalPrinterStore.getSavedPrinterName();
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FilledButton.icon(
                                onPressed: _isPrinting
                                    ? null
                                    : () => _printPdf(context),
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF10B981),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 10),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.horizontal(
                                      left: const Radius.circular(12),
                                      right:
                                          (savedPrinterName != null && !kIsWeb)
                                              ? Radius.zero
                                              : const Radius.circular(12),
                                    ),
                                  ),
                                ),
                                icon: _isPrinting
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white),
                                      )
                                    : const Icon(Icons.print_rounded, size: 15),
                                label: const Text(
                                  'Chop etish',
                                  style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12),
                                ),
                              ),
                              if (savedPrinterName != null && !kIsWeb)
                                Container(
                                  height: 38,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFF059669),
                                    borderRadius: BorderRadius.horizontal(
                                        right: Radius.circular(12)),
                                  ),
                                  child: IconButton(
                                    icon: const Icon(Icons.tune_rounded,
                                        size: 16, color: Colors.white),
                                    tooltip:
                                        'Printerni almashtirish ($savedPrinterName)',
                                    onPressed: _isPrinting
                                        ? null
                                        : () => _printPdf(context,
                                            forcePickPrinter: true),
                                  ),
                                ),
                              if (kIsWeb) ...[
                                const SizedBox(width: 4),
                                PopupMenuButton<String>(
                                  tooltip: 'Chop etish turi',
                                  icon: const Icon(Icons.more_vert_rounded,
                                      size: 18),
                                  onSelected: (val) {
                                    if (val == 'html') {
                                      _printPdf(context, forcePdf: false);
                                    } else if (val == 'pdf') {
                                      _printPdf(context, forcePdf: true);
                                    }
                                  },
                                  itemBuilder: (ctx) => [
                                    const PopupMenuItem(
                                      value: 'html',
                                      child: Row(
                                        children: [
                                          Icon(Icons.print_rounded,
                                              size: 16,
                                              color: Color(0xFF10B981)),
                                          SizedBox(width: 8),
                                          Text(
                                              'Brauzer orqali (Tavsiya / Oddiy)',
                                              style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600)),
                                        ],
                                      ),
                                    ),
                                    const PopupMenuItem(
                                      value: 'pdf',
                                      child: Row(
                                        children: [
                                          Icon(Icons.picture_as_pdf_rounded,
                                              size: 16,
                                              color: Color(0xFFEF4444)),
                                          SizedBox(width: 8),
                                          Text('PDF orqali chop etish',
                                              style: TextStyle(fontSize: 12)),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Widget _dashedLine() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = (constraints.maxWidth / 7).floor();
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: List.generate(
            count,
            (_) => const SizedBox(
              width: 4,
              height: 1.4,
              child: DecoratedBox(
                decoration: BoxDecoration(color: Colors.black),
              ),
            ),
          ),
        );
      },
    );
  }

  static Widget _receiptRow(
    String label,
    String value, {
    bool isBold = false,
    double fontSize = 12,
    Color? valueColor,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          flex: 4,
          child: Text(
            label,
            style: TextStyle(
              fontFamily: 'Courier',
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              color: Colors.black,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          flex: 6,
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontFamily: 'Courier',
              fontSize: fontSize,
              fontWeight: isBold ? FontWeight.w900 : FontWeight.w800,
              color: valueColor ?? Colors.black,
            ),
          ),
        ),
      ],
    );
  }
}
