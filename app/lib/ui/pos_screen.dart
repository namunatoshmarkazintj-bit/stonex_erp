import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../core/brand.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../data/local_image_store.dart';
import '../data/repositories.dart';
import '../data/role_permissions_store.dart';
import '../domain/models.dart';
import '../state/cart_controller.dart';
import '../state/currency_controller.dart';
import 'camera_capture_dialog.dart';
import 'common.dart';
import 'qr_scanner_screen.dart';
import '../state/auth_controller.dart';
import 'receipt_dialog.dart';
import 'stone_services_dialog.dart';

/// Kassada narxi oshirilgan mahsulot rangi
const _priceUpColor = Color(0xFF10B981);

String _u(String unit) => unit == 'm2' ? 'm²' : unit;

double _roundClean(double val) {
  if ((val - val.round()).abs() < 0.01) {
    return val.roundToDouble();
  }
  return double.parse(val.toStringAsFixed(3));
}

BoxDecoration _cardBox({Color? color, double radius = 22}) => BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      boxShadow: const [
        BoxShadow(
            color: Color(0x0F000000), blurRadius: 12, offset: Offset(0, 4))
      ],
    );

ShapeBorder get _dialogShape =>
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(24));

bool _isCategoryMatch(Product p, String selectedCategory) {
  if (p.isService) return false;
  if (selectedCategory == 'Barchasi') return true;

  String norm(String s) => s
      .toLowerCase()
      .replaceAll('‘', "'")
      .replaceAll('’', "'")
      .replaceAll('ʻ', "'")
      .replaceAll('ʼ', "'")
      .replaceAll('`', "'")
      .trim();

  final sel = norm(selectedCategory);

  // 1. Mahsulotning o'z kategoriyasi bilan solishtirish
  if (p.category != null && p.category!.trim().isNotEmpty) {
    final cat = norm(p.category!);
    if (cat == sel) return true;
    if (sel == 'kerama granit' &&
        (cat.contains('keramo') ||
            cat.contains('kerama') ||
            cat.contains('plitka'))) return true;
    if (sel == 'granit' &&
        cat.contains('granit') &&
        !cat.contains('kerama') &&
        !cat.contains('keramo')) return true;
    if (sel.startsWith("qo'shimcha") &&
        (cat.contains("qo'shimcha") ||
            cat.contains('material') ||
            cat.contains('aksessuar') ||
            cat.contains('kley'))) return true;
    if (sel == 'kafel' && (cat.contains('kafel') || cat.contains('plita')))
      return true;
    if (sel == 'marmar' && cat.contains('marmar')) return true;
    if (sel == 'xomashyo' && cat.contains('xomashyo')) return true;
    if (sel.startsWith('tayyor') && cat.contains('tayyor')) return true;
  }

  // 2. Mahsulot nomi bo'yicha intellektual moslik
  final n = norm(p.name);
  if (n.contains(sel)) return true;

  if (sel == 'kerama granit' &&
      (n.contains('keramogranit') ||
          n.contains('keramo') ||
          n.contains('kerama'))) return true;
  if (sel == 'granit' &&
      (n.contains('angola') ||
          n.contains('tan brown') ||
          n.contains('black crystal') ||
          n.contains('granit'))) {
    if (p.category == null || !norm(p.category!).contains('keram')) return true;
  }
  if (sel == 'marmar' &&
      (n.contains('miramir') ||
          n.contains('marmar') ||
          n.contains('travertin'))) return true;
  if (sel == 'kafel' && (n.contains('kafel') || n.contains('plita')))
    return true;
  if (sel.startsWith("qo'shimcha") &&
      (n.contains('kley') ||
          n.contains('akfix') ||
          n.contains('disk') ||
          n.contains('cherepashka') ||
          n.contains("chizg'ich") ||
          n.contains('qalamtarosh') ||
          n.contains('qalamqosh') ||
          n.contains('rizak'))) return true;
  if (sel == 'xomashyo' &&
      (n.contains('sim') || n.contains('blok') || n.contains('xomashyo')))
    return true;

  return false;
}

class PosScreen extends StatefulWidget {
  const PosScreen({super.key});
  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  final _search = TextEditingController();
  late Future<List<Product>> _future;
  String _selectedCategory = 'Barchasi';
  int _mobileTab = 0; // 0: Katalog, 1: Savat
  bool _isScannerOpen = false;

  static const _categories = [
    'Barchasi',
    'Marmar',
    'Kerama granit',
    'Kafel',
    'Tayyor mahsulot',
    'Xomashyo',
    'Qo‘shimcha',
  ];

  ProductRepository get _repo => context.read<AppRepositories>().products;

  final StringBuffer _scannerBuffer = StringBuffer();
  DateTime _lastScannerKeystroke = DateTime.fromMillisecondsSinceEpoch(0);
  bool _isScannerBurst = false;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    _future = context.read<AppRepositories>().products.list();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _search.dispose();
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return false;

    // F2 tugmasi: Kamera QR skaneri oynasi
    if (event.logicalKey == LogicalKeyboardKey.f2) {
      if (!_isScannerOpen && mounted) {
        _openQrScanner();
      }
      return true;
    }

    final now = DateTime.now();
    final elapsedMs = now.difference(_lastScannerKeystroke).inMilliseconds;
    _lastScannerKeystroke = now;

    // Agar klavishlar orasidagi vaqt 500ms dan ko'p bo'lsa, yangi skanerlash deb hisoblaymiz
    if (elapsedMs > 500) {
      _scannerBuffer.clear();
      _isScannerBurst = false;
    } else if (elapsedMs < 75) {
      // 75ms dan tez kelyapti -> 100% apparat shtrix-kod skaneri
      _isScannerBurst = true;
    }

    // Enter yoki NumpadEnter: Skaner uzatishni tugatdi!
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      final code = _scannerBuffer.toString().trim();
      _scannerBuffer.clear();
      _isScannerBurst = false;

      // Agar skaner orqali kod kelgan bo'lsa
      if (code.isNotEmpty && code.length >= 2) {
        _search.clear();
        _onSubmit(code);
        return true;
      }
      return false;
    }

    // Bosilgan belgilarni buferga yig'ish (harflar, sonlar, tire va hk.)
    final char = event.character;
    if (char != null && char.isNotEmpty) {
      final codeUnit = char.codeUnitAt(0);
      if (codeUnit >= 32 && codeUnit <= 126) {
        _scannerBuffer.write(char);
      }
    }

    return false;
  }

  void _reload() {
    setState(() {
      _future = _repo.list();
    });
  }

  Future<void> _openQrScanner() async {
    if (_isScannerOpen) return;
    _isScannerOpen = true;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    if (wide && Platform.isWindows) {
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => _DesktopQrScannerDialog(
          onCartUpdated: () {
            if (mounted) setState(() {});
          },
        ),
      );
    } else {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (ctx) => QrScannerScreen(
            onCartUpdated: () {
              if (mounted) setState(() {});
            },
            onGoToCart: () {
              if (mounted) {
                setState(() {
                  _mobileTab = 1;
                });
              }
            },
          ),
        ),
      );
    }
    _isScannerOpen = false;
    if (mounted) _reload();
  }

  Future<void> _onSubmit(String text) async {
    final code = text.trim();
    if (code.isEmpty || _isSubmitting) return;
    _isSubmitting = true;

    try {
      if (isReceiptQr(code)) {
        final saleId = extractSaleId(code);
        if (saleId != null) {
          try {
            final sales = await context
                .read<AppRepositories>()
                .sales
                .listSales(limit: 500);
            final matched = sales.where((s) => s.id == saleId).firstOrNull;
            if (matched != null && mounted) {
              _search.clear();
              await ReceiptDialog.show(context, matched);
              return;
            }
          } catch (_) {}
        }
      }

      Product? p = await _repo.findByCode(code);
      if (p == null) {
        // Mahalliy ro'yxatdan ham qidirib ko'ramiz (SKU, QR kod, ID)
        final list = await _future;
        final clean = code.toLowerCase();
        p = list
            .where((item) =>
                item.qrCode.trim().toLowerCase() == clean ||
                item.sku.trim().toLowerCase() == clean ||
                item.id.toString() == clean ||
                'stx-${item.id}' == clean ||
                'stx${item.id}' == clean)
            .firstOrNull;
      }

      if (!mounted) return;
      if (p != null) {
        context.read<CartController>().add(p);
        _search.clear();
        _reload();
        try {
          HapticFeedback.mediumImpact();
        } catch (_) {}
        showMessage(context, '✅ “${p.name}” savatga qo‘shildi!');
      } else {
        showMessage(context, 'Bu kod bo‘yicha mahsulot topilmadi: "$code"',
            error: true);
      }
    } catch (e) {
      if (mounted) showMessage(context, e.toString(), error: true);
    } finally {
      _isSubmitting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cartController = context.watch<CartController>();
    final wide = MediaQuery.sizeOf(context).width >= 900;

    final searchAndFilter = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Vault qidiruv paneli va QR Skaner
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: TextField(
                  controller: _search,
                  autofocus: wide,
                  style: TextStyle(
                      fontSize: 13,
                      color: context.inkColor,
                      fontWeight: FontWeight.w500),
                  textAlignVertical: TextAlignVertical.center,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: context.cardColor,
                    isDense: true,
                    hintText: 'Qidirish yoki kod yozing...',
                    hintStyle:
                        const TextStyle(fontSize: 13, color: AppColors.muted),
                    prefixIcon: const Icon(Icons.search_rounded,
                        size: 20, color: AppColors.muted),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              _search.clear();
                              setState(() {});
                            },
                          ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(30),
                        borderSide: BorderSide(color: context.borderColor)),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(30),
                        borderSide: BorderSide(color: context.borderColor)),
                    focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(30),
                        borderSide: BorderSide(
                            color: context.isDark
                                ? AppColors.neonLime
                                : AppColors.ink,
                            width: 1.5)),
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: _onSubmit,
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 44,
              child: FilledButton.icon(
                onPressed: _openQrScanner,
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
                label: Text(
                  wide ? 'QR Skaner (F2)' : 'QR',
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 13),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor:
                      context.isDark ? AppColors.neonLime : AppColors.darkCard,
                  foregroundColor:
                      context.isDark ? AppColors.ink : Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30)),
                  padding: EdgeInsets.symmetric(horizontal: wide ? 18 : 14),
                  elevation: 0,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // Kategoriya pill chiplari
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: _categories.map((c) {
              final sel = _selectedCategory == c;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(
                    c,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                      color: sel
                          ? (context.isDark ? AppColors.ink : Colors.white)
                          : context.inkColor,
                    ),
                  ),
                  selected: sel,
                  selectedColor:
                      context.isDark ? AppColors.neonLime : AppColors.darkCard,
                  backgroundColor: context.cardColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(
                        color: sel
                            ? (context.isDark
                                ? AppColors.neonLime
                                : AppColors.darkCard)
                            : context.borderColor),
                  ),
                  showCheckmark: false,
                  onSelected: (_) {
                    setState(() {
                      _selectedCategory = c;
                    });
                  },
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );

    final products = Column(children: [
      searchAndFilter,
      const SizedBox(height: 14),
      Expanded(
        child: FutureBuilder<List<Product>>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError)
              return ErrorView(
                  message: snap.error.toString(), onRetry: _reload);
            if (!snap.hasData)
              return const Center(child: CircularProgressIndicator());
            var items = snap.data!.where((p) => !p.isService).toList();

            final query = _search.text.trim().toLowerCase();
            if (query.isNotEmpty) {
              items = items.where((p) {
                final n = p.name.toLowerCase();
                final sku = p.sku.toLowerCase();
                final qr = p.qrCode.toLowerCase();
                return n.contains(query) ||
                    sku.contains(query) ||
                    qr.contains(query);
              }).toList();
            }

            if (_selectedCategory != 'Barchasi') {
              items = items
                  .where((p) => _isCategoryMatch(p, _selectedCategory))
                  .toList();
            }

            // Kassirni chalg'itmaslik uchun tugagan mahsulotlarni eng pastga joylashtiramiz
            final inStock = items.where((p) => p.stock > 0).toList();
            final outOfStock = items.where((p) => p.stock <= 0).toList();
            items = [...inStock, ...outOfStock];

            if (items.isEmpty) {
              return const _EmptyState(
                icon: Icons.search_off_rounded,
                title: 'Mahsulot topilmadi',
                hint: 'Boshqa nom yoki kod bilan urinib ko‘ring',
              );
            }
            return GridView.builder(
              padding: const EdgeInsets.only(bottom: 8),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 220,
                mainAxisExtent: 214,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
              ),
              itemCount: items.length,
              itemBuilder: (_, i) => _ProductCard(
                key: ValueKey(items[i].id),
                product: items[i],
                index: i,
                onTap: () {
                  context.read<CartController>().add(items[i]);
                  if (!wide) {
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        behavior: SnackBarBehavior.floating,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16)),
                        content: Text('${items[i].name} savatga qo‘shildi'),
                        duration: const Duration(seconds: 1),
                      ),
                    );
                  }
                },
              ),
            );
          },
        ),
      ),
    ]);

    final cart = _CartPanel(onSold: _reload);

    if (wide) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(28, 4, 28, 24),
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(flex: 5, child: products),
          const SizedBox(width: 20),
          Expanded(flex: 3, child: cart),
        ]),
      );
    }

    // Mobil qurilmalar (Smartfonlar) uchun toza tabli ko'rinish
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
      child: Column(
        children: [
          // Mobil tab tugmalari
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: context.isDark ? const Color(0xFF161B22) : Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: context.borderColor),
            ),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => setState(() => _mobileTab = 0),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: _mobileTab == 0
                            ? (context.isDark
                                ? AppColors.neonLime
                                : AppColors.darkCard)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'Katalog',
                        style: TextStyle(
                          color: _mobileTab == 0
                              ? (context.isDark ? AppColors.ink : Colors.white)
                              : context.mutedColor,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => setState(() => _mobileTab = 1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: _mobileTab == 1
                            ? (context.isDark
                                ? AppColors.neonLime
                                : AppColors.darkCard)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      alignment: Alignment.center,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            'Savat',
                            style: TextStyle(
                              color: _mobileTab == 1
                                  ? (context.isDark
                                      ? AppColors.ink
                                      : Colors.white)
                                  : context.mutedColor,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                          if (cartController.lines.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: _mobileTab == 1
                                    ? (context.isDark
                                        ? AppColors.ink
                                        : AppColors.neonLime)
                                    : (context.isDark
                                        ? AppColors.neonLime
                                            .withValues(alpha: 0.2)
                                        : AppColors.greenSoft),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${cartController.lines.length}',
                                style: TextStyle(
                                  color: _mobileTab == 1 && context.isDark
                                      ? AppColors.neonLime
                                      : AppColors.ink,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ],
                          if (cartController.heldCarts.isNotEmpty) ...[
                            const SizedBox(width: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFD97706),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '⏸${cartController.heldCarts.length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _mobileTab == 0 ? products : cart,
          ),
          if (_mobileTab == 0 && cartController.lines.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.darkCard,
                borderRadius: BorderRadius.circular(20),
                boxShadow: const [
                  BoxShadow(
                      color: Color(0x22000000),
                      blurRadius: 10,
                      offset: Offset(0, 4))
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${cartController.lines.length} ta mahsulot',
                          style: const TextStyle(
                              color: Color(0xFFA9BDB0), fontSize: 11),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          money(cartController.total),
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 15),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: () => setState(() => _mobileTab = 1),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.neonLime,
                      foregroundColor: AppColors.ink,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                    ),
                    icon: const Icon(Icons.shopping_cart_checkout_rounded,
                        size: 16),
                    label: const Text('Savat',
                        style: TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 12)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Mahsulot kartasi
// ---------------------------------------------------------------------------

class _ProductCard extends StatefulWidget {
  const _ProductCard(
      {super.key,
      required this.product,
      required this.index,
      required this.onTap});
  final Product product;
  final int index;
  final VoidCallback onTap;
  @override
  State<_ProductCard> createState() => _ProductCardState();
}

class _ProductCardState extends State<_ProductCard> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    final out = p.stock <= 0;
    final lifted = _hover && !out;
    final intro = Duration(milliseconds: 320 + widget.index.clamp(0, 10) * 45);

    final cart = context.watch<CartController>();
    final inCartLines = cart.lines.where((l) => l.product.id == p.id).toList();
    final inCart = inCartLines.isNotEmpty;
    final inCartCount =
        inCartLines.fold<double>(0, (sum, l) => sum + l.quantity);

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: intro,
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child:
            Transform.translate(offset: Offset(0, (1 - t) * 22), child: child),
      ),
      child: MouseRegion(
        cursor: out ? SystemMouseCursors.forbidden : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: out ? null : widget.onTap,
          onTapDown: out ? null : (_) => setState(() => _down = true),
          onTapUp: (_) => setState(() => _down = false),
          onTapCancel: () => setState(() => _down = false),
          child: AnimatedScale(
            scale: _down ? 0.97 : 1,
            duration: const Duration(milliseconds: 100),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(0, lifted ? -4 : 0, 0),
              decoration: BoxDecoration(
                color: context.cardColor,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: lifted ? AppColors.green : context.borderColor,
                    width: 1.4),
                boxShadow: [
                  BoxShadow(
                    color: Color(lifted ? 0x24000000 : 0x0A000000),
                    blurRadius: lifted ? 20 : 10,
                    offset: Offset(0, lifted ? 8 : 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(19),
                child: Opacity(
                  opacity: out ? 0.55 : 1,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Katta rasm qismi (Image Banner)
                      SizedBox(
                        height: 104,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ProductThumbnail(
                              imageUrl: p.imageUrl,
                              name: p.name,
                              width: double.infinity,
                              height: 104,
                              borderRadiusGeometry: const BorderRadius.vertical(
                                  top: Radius.circular(19)),
                            ),
                            if (p.effectiveCategory.isNotEmpty)
                              Positioned(
                                bottom: 6,
                                left: 6,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2.5),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.65),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    p.effectiveCategory,
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            // Qoldiq belgisi (Stock badge)
                            Positioned(
                              top: 8,
                              right: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: out
                                      ? const Color(0xFFE53935)
                                      : Colors.black.withValues(alpha: 0.65),
                                  borderRadius: BorderRadius.circular(12),
                                  boxShadow: const [
                                    BoxShadow(
                                        color: Color(0x22000000),
                                        blurRadius: 4,
                                        offset: Offset(0, 2)),
                                  ],
                                ),
                                child: Text(
                                  out
                                      ? 'Tugagan'
                                      : 'Qoldiq: ${qty(p.stock)} ${_u(p.unit)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                            // Katta ko'rish (Zoom preview) tugmasi agar rasm bo'lsa
                            if (p.imageUrl != null &&
                                p.imageUrl!.trim().isNotEmpty)
                              Positioned(
                                top: 8,
                                left: 8,
                                child: Material(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  borderRadius: BorderRadius.circular(10),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => showProductImagePreview(
                                      context,
                                      imageUrl: p.imageUrl,
                                      name: p.name,
                                      subtitle:
                                          '${money(p.price)} / ${_u(p.unit)} • Qoldiq: ${qty(p.stock)} ${_u(p.unit)}',
                                    ),
                                    child: const Padding(
                                      padding: EdgeInsets.all(5),
                                      child: Icon(Icons.fullscreen_rounded,
                                          color: Colors.white, size: 16),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      // Mahsulot matni va narxi
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                p.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  height: 1.22,
                                  color: context.inkColor,
                                ),
                              ),
                              if (p.sortLabel.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: context.isDark
                                          ? const Color(0xFF332512)
                                          : const Color(0xFFFEF3C7),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      p.sortLabel,
                                      style: const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFFD97706)),
                                    ),
                                  ),
                                )
                              else if (p.color != null && p.color!.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: StoneColorBadge(
                                      colorName: p.color!, fontSize: 9.5),
                                ),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          money(p.price),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w800,
                                            color: context.isDark
                                                ? AppColors.neonLime
                                                : AppColors.ink,
                                          ),
                                        ),
                                        if (Brand.usesUsd)
                                        Text(
                                          '${moneyUsd(context.watch<CurrencyController>().toUsd(p.price))} / ${_u(p.unit)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                              color: context.mutedColor),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 180),
                                    padding: EdgeInsets.symmetric(
                                        horizontal: inCart ? 8 : 0),
                                    height: 34,
                                    constraints:
                                        const BoxConstraints(minWidth: 34),
                                    decoration: BoxDecoration(
                                      color: inCart
                                          ? const Color(
                                              0xFFF59E0B) // Savatda bo'lsa sariq / amber
                                          : (lifted
                                              ? AppColors.neonLime
                                              : (context.isDark
                                                  ? const Color(0xFF21262D)
                                                  : AppColors.darkCard)),
                                      borderRadius: BorderRadius.circular(10),
                                      boxShadow: inCart
                                          ? [
                                              BoxShadow(
                                                color: const Color(0xFFF59E0B)
                                                    .withValues(alpha: 0.45),
                                                blurRadius: 8,
                                                offset: const Offset(0, 2),
                                              ),
                                            ]
                                          : null,
                                    ),
                                    child: inCart
                                        ? Row(
                                            mainAxisSize: MainAxisSize.min,
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              const Icon(
                                                Icons.shopping_cart_rounded,
                                                color: Color(0xFF161B22),
                                                size: 15,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                qty(inCartCount),
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w900,
                                                  color: Color(0xFF161B22),
                                                ),
                                              ),
                                            ],
                                          )
                                        : Icon(
                                            Icons.add_shopping_cart_rounded,
                                            color: lifted
                                                ? AppColors.ink
                                                : Colors.white,
                                            size: 16,
                                          ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState(
      {required this.icon, required this.title, required this.hint});
  final IconData icon;
  final String title, hint;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 72,
            height: 72,
            decoration: const BoxDecoration(
                color: AppColors.greenSoft, shape: BoxShape.circle),
            child: Icon(icon, size: 34, color: AppColors.green),
          ),
          const SizedBox(height: 14),
          Text(title,
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(hint,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: AppColors.muted)),
        ]),
      );
}

// ---------------------------------------------------------------------------
// Savat
// ---------------------------------------------------------------------------

class _EditPriceDialog extends StatefulWidget {
  const _EditPriceDialog({required this.line});
  final CartLine line;

  @override
  State<_EditPriceDialog> createState() => _EditPriceDialogState();
}

/// Bir birlik narxi va jami ayriladigan summa bir-biriga bog'liq o'zgaradi.
class _EditPriceDialogState extends State<_EditPriceDialog> {
  late final TextEditingController _priceCtrl;
  late final TextEditingController _deductCtrl;
  double? _price;
  String? _err;
  bool _checking = false;

  double get _base => widget.line.basePrice;
  double get _qty => widget.line.baseQty > 0 ? widget.line.baseQty : 1.0;

  static String _fmt(double v) => v
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');

  @override
  void initState() {
    super.initState();
    _price = widget.line.unitPrice;
    _priceCtrl = TextEditingController(text: _fmt(_price!));
    _deductCtrl = TextEditingController(text: _deductText(_price));
  }

  @override
  void dispose() {
    _priceCtrl.dispose();
    _deductCtrl.dispose();
    super.dispose();
  }

  String _deductText(double? price) => price != null && price < _base - 0.005
      ? ((_base - price) * _qty).round().toString()
      : '';

  void _onPriceChanged(String raw) => setState(() {
        _err = null;
        _price = parseInput(raw);
        _deductCtrl.text = _deductText(_price);
      });

  void _onDeductChanged(String raw) => setState(() {
        _err = null;
        final d = raw.trim().isEmpty ? 0.0 : parseInput(raw);
        _price = d == null ? null : _base - d / _qty;
        _priceCtrl.text = _price != null && _price! > 0 ? _fmt(_price!) : '';
      });

  Future<void> _submit() async {
    if (_checking) return;
    final v = _price;
    if (v == null || v < 0.01) {
      setState(() => _err = 'Narxni to‘g‘ri kiriting');
      return;
    }
    var belowCost = widget.line.isBelowCostAt(v);
    // Tannarx yashirilgan rollarda (masalan, kassir) server tekshiradi
    final p = widget.line.product;
    if (!belowCost && !p.isService && p.costPrice <= 0 && v < _base - 0.005) {
      setState(() => _checking = true);
      try {
        belowCost = await context
                .read<AppRepositories>()
                .products
                .checkPriceBelowCost(p.id, v) ??
            false;
      } catch (_) {
      } finally {
        if (mounted) setState(() => _checking = false);
      }
    }
    if (!mounted) return;
    if (belowCost) {
      setState(() => _err = 'Tannarxdan past narxda sotib bo‘lmaydi');
      return;
    }
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.line;
    final unit = _u(l.product.unit);
    final diff = (_price ?? _base) - _base;
    final lowered = _price != null && _price! > 0 && diff < -0.005;
    final raised = diff > 0.005;
    final formatters = [
      FilteringTextInputFormatter.allow(RegExp(r'[0-9., ]')),
    ];

    return AlertDialog(
      backgroundColor: context.cardColor,
      surfaceTintColor: Colors.transparent,
      shape: _dialogShape,
      title: Text(l.product.name,
          style: const TextStyle(fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Asl narx: ${money(_base)} / $unit',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: context.subtextColor)),
              const SizedBox(height: 12),
              TextField(
                controller: _priceCtrl,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: formatters,
                decoration: InputDecoration(
                  labelText: 'Sotish narxi (1 $unit uchun)',
                  suffixText: 'so‘m',
                  errorText: _err,
                ),
                onChanged: _onPriceChanged,
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _deductCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: formatters,
                decoration: InputDecoration(
                  labelText: 'Jami chegirma (${qty(_qty)} $unit uchun)',
                  hintText: '0',
                  prefixText: '- ',
                  suffixText: 'so‘m',
                ),
                onChanged: _onDeductChanged,
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 10),
              Text(
                lowered
                    ? 'Chegirma: -${money(-diff)} / $unit  ·  jami -${money(-diff * _qty)}'
                    : raised
                        ? 'Narx oshirildi: +${money(diff)} / $unit  ·  jami +${money(diff * _qty)}'
                        : 'Narx faqat shu savdo uchun o‘zgaradi',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight:
                      lowered || raised ? FontWeight.w700 : FontWeight.w500,
                  color: lowered
                      ? AppColors.danger
                      : raised
                          ? _priceUpColor
                          : context.mutedColor,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (l.manualPrice != null)
          TextButton(
            onPressed: () => Navigator.pop(context, _base),
            child: const Text('Asl narxga qaytarish'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Bekor'),
        ),
        FilledButton(
            onPressed: _checking ? null : _submit,
            child: const Text('Saqlash')),
      ],
    );
  }
}

class _CartPanel extends StatelessWidget {
  const _CartPanel({required this.onSold});
  final VoidCallback onSold;

  /// Qalamcha: shu savdo uchun bir martalik narx (asl narxga tegilmaydi).
  Future<void> _editPrice(BuildContext context, CartLine l) async {
    final cart = context.read<CartController>();
    final price = await showDialog<double>(
        context: context, builder: (_) => _EditPriceDialog(line: l));
    if (price != null) cart.setManualPrice(l, price);
  }

  Future<void> _editQty(BuildContext context, CartLine l) async {
    final cart = context.read<CartController>();
    final ctrl = TextEditingController(text: qty(l.quantity));
    var inDona = l.inDona;
    var inPachka = l.inPachka;
    final canPachka =
        l.product.hasPachka || l.product.unit == 'm2' || l.product.unit == 'm²';
    final boxSize = l.product.effectiveBoxM2 ?? 1.44;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: context.cardColor,
          surfaceTintColor: Colors.transparent,
          shape: _dialogShape,
          title: Text(l.product.name,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 320,
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText:
                          'Miqdor (${inPachka ? "pachka" : (inDona ? "dona" : _u(l.product.unit))})',
                    ),
                    onChanged: (_) => setS(() {}),
                  ),
                  if (canPachka || l.product.hasDona) ...[
                    const SizedBox(height: 12),
                    SegmentedButton<String>(
                      segments: [
                        ButtonSegment(
                            value: 'base', label: Text(_u(l.product.unit))),
                        if (canPachka)
                          ButtonSegment(
                            value: 'pachka',
                            label: Text('pachka (${qty(boxSize)} m²)'),
                          ),
                        if (l.product.hasDona)
                          ButtonSegment(
                            value: 'dona',
                            label: Text(
                                'dona (${qty(l.product.effectiveDonaM2 ?? l.product.donaM2 ?? 0.25)} m²)'),
                          ),
                      ],
                      selected: {
                        inPachka ? 'pachka' : (inDona ? 'dona' : 'base')
                      },
                      onSelectionChanged: (s) {
                        setS(() {
                          final cur = parseInput(ctrl.text) ?? 0;
                          final box = boxSize;
                          final dona = l.product.effectiveDonaM2 ??
                              l.product.donaM2 ??
                              (box / 2.0);

                          // Asosiy m2 ga aylantirish
                          double currentBase = cur;
                          if (inPachka) {
                            currentBase = cur * box;
                          } else if (inDona) {
                            currentBase = cur * dona;
                          }

                          final target = s.first;
                          if (target == 'pachka') {
                            inPachka = true;
                            inDona = false;
                            ctrl.text = qty(_roundClean(currentBase / box));
                          } else if (target == 'dona') {
                            inPachka = false;
                            inDona = true;
                            ctrl.text = qty(_roundClean(currentBase / dona));
                          } else {
                            inPachka = false;
                            inDona = false;
                            ctrl.text = qty(_roundClean(currentBase));
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 8),
                    Builder(builder: (_) {
                      final cur = parseInput(ctrl.text) ?? 0;
                      final box = boxSize;
                      final propText = inPachka
                          ? '${qty(cur)} pachka = ${qty(_roundClean(cur * box))} m²'
                          : (inDona
                              ? '${qty(cur)} dona = ${qty(_roundClean(cur * (l.product.effectiveDonaM2 ?? l.product.donaM2 ?? (box / 2.0))))} m²'
                              : '${qty(cur)} m² = ${qty(_roundClean(cur / box))} pachka');
                      return Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: (context.isDark
                                  ? AppColors.neonLime
                                  : const Color(0xFF0D9488))
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '🔄 Proporsional: $propText',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: context.isDark
                                ? AppColors.neonLime
                                : const Color(0xFF0F766E),
                          ),
                        ),
                      );
                    }),
                  ],
                  if (l.product.isStoneOrTile) ...[
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx, false);
                        _openStoneService(context, l.product,
                            initialM2: l.quantity);
                      },
                      icon: const Icon(Icons.design_services_rounded, size: 16),
                      label: const Text('✂️ Toshga ishlov berish xizmatlari'),
                    ),
                  ],
                ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Bekor')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('OK')),
          ],
        ),
      ),
    );
    final v = parseInput(ctrl.text);
    ctrl.dispose();
    if (ok == true && v != null && v > 0) {
      cart.update(l, quantity: v, inDona: inDona, inPachka: inPachka);
    }
  }

  Future<void> _openCutCalculator(BuildContext context, CartLine l) async {
    final cart = context.read<CartController>();
    // Bo'yi faqat santimetrda (sm), Eni esa metrda (m) kiritiladi va hisoblanadi
    final initialLenSm = l.cutLength != null ? (l.cutLength! * 100) : 120.0;
    final lengthCtrl = TextEditingController(
      text: initialLenSm % 1 == 0
          ? initialLenSm.toInt().toString()
          : initialLenSm.toString(),
    );
    final initialWidM = l.cutWidth != null ? l.cutWidth! : 0.6;
    final widthCtrl = TextEditingController(
      text: initialWidM % 1 == 0
          ? initialWidM.toInt().toString()
          : initialWidM.toString(),
    );
    final countCtrl = TextEditingController(
        text: l.cutPieces != null ? l.cutPieces.toString() : '1');
    final initialThickness = l.cutThickness ?? l.product.thickness ?? 2.0;
    final thicknessCtrl = TextEditingController(
      text: initialThickness > 0
          ? (initialThickness % 1 == 0
              ? initialThickness.toInt().toString()
              : initialThickness.toString())
          : '2.0',
    );

    double calcArea() {
      final lenSm = parseInput(lengthCtrl.text) ?? 0;
      final widM = parseInput(widthCtrl.text) ?? 0;
      final cnt = parseInput(countCtrl.text) ?? 1;
      final lenM = lenSm / 100; // Bo'yi faqat sm dan metrga
      return (lenM * widM * cnt);
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final area = calcArea();
          final lineSum = area * l.unitPrice;

          return AlertDialog(
            backgroundColor: context.cardColor,
            shape: _dialogShape,
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.neonLime.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.straighten_rounded,
                      color: AppColors.ink, size: 22),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Razmer / Kesish Kalkulyatori',
                          style: TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 16)),
                      Text(l.displayName,
                          style: TextStyle(
                              fontSize: 12, color: context.subtextColor)),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 380,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: context.isDark
                            ? const Color(0xFF21262D)
                            : const Color(0xFFEFF2F6),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.straighten_rounded,
                              size: 16,
                              color: context.isDark
                                  ? AppColors.neonLime
                                  : AppColors.ink),
                          const SizedBox(width: 8),
                          Text(
                            'Bo‘yi faqat santimetrda (sm) · Eni metrda (m)',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: context.inkColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: lengthCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Bo‘yi (sm)',
                              hintText: '120',
                              suffixText: 'sm',
                            ),
                            onChanged: (_) => setS(() {}),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: widthCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Eni (m)',
                              hintText: '0.6',
                              suffixText: 'm',
                            ),
                            onChanged: (_) => setS(() {}),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: countCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Soni (dona)',
                              hintText: '1',
                              prefixIcon: Icon(Icons.pin_rounded, size: 18),
                            ),
                            onChanged: (_) => setS(() {}),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: thicknessCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Qalinligi (sm)',
                              hintText: '2.0',
                              prefixIcon: Icon(Icons.layers_outlined, size: 18),
                            ),
                            onChanged: (_) => setS(() {}),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.neonLime.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                            color: AppColors.neonLime.withValues(alpha: 0.4)),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('Hisoblangan maydon:',
                                  style: TextStyle(
                                      fontSize: 13, color: context.inkColor)),
                              Text(
                                '${area.toStringAsFixed(3)} m²',
                                style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 17,
                                    color: context.isDark
                                        ? AppColors.neonLime
                                        : AppColors.ink),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('Jami summa:',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: context.subtextColor)),
                              Text(
                                money(lineSum),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                    color: AppColors.green),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Bekor'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: FilledButton.styleFrom(
                  backgroundColor:
                      context.isDark ? AppColors.neonLime : AppColors.darkCard,
                  foregroundColor:
                      context.isDark ? AppColors.ink : Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                ),
                child: const Text('Qo‘llash',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          );
        },
      ),
    );

    if (ok == true && context.mounted) {
      final lenSm = parseInput(lengthCtrl.text) ?? 0;
      final widM = parseInput(widthCtrl.text) ?? 0;
      final cnt = (parseInput(countCtrl.text) ?? 1).toInt();
      final thick = parseInput(thicknessCtrl.text) ?? initialThickness;
      final lenM = lenSm / 100;
      final area = lenM * widM * cnt;
      if (area > 0) {
        final thickStr =
            thick > 0 ? '${thick % 1 == 0 ? thick.toInt() : thick} sm' : '';
        final lenStr = '${lenSm % 1 == 0 ? lenSm.toInt() : lenSm} sm';
        final widStr = '${widM % 1 == 0 ? widM.toInt() : widM} m';
        final spec = thickStr.isNotEmpty
            ? '$lenStr × $widStr ($thickStr, $cnt dona)'
            : '$lenStr × $widStr ($cnt dona)';
        cart.update(
          l,
          quantity: double.parse(area.toStringAsFixed(3)),
          cutLength: lenM,
          cutWidth: widM,
          cutThickness: thick,
          cutPieces: cnt,
          cutSpec: spec,
        );
      }
    }
  }

  Future<void> _openStoneService(BuildContext context, Product p,
      {double? initialM2}) async {
    final user = context.read<AuthController>().user;
    if (user != null) {
      await StoneServicesDialog.show(context,
          user: user, product: p, initialM2: initialM2);
    }
  }

  Future<void> _checkout(BuildContext context) async {
    final cart = context.read<CartController>();
    final result = await showDialog<_CheckoutInput>(
        context: context,
        builder: (_) => _CheckoutDialog(
            total: cart.total,
            priceDiscount: cart.priceDiscount,
            lines: cart.lines));
    if (result == null || !context.mounted) return;
    final savedPrices = {for (final l in cart.lines) l: l.unitPriceOverride};
    try {
      if (result.discount != null && result.discount! > 0) {
        applyCartDiscount(cart.lines, result.discount!);
      }
      final res = await cart.checkout(
        paid: result.paid,
        currencyRate: result.currencyRate,
        paidUzs: result.paidUzs,
        paidUsd: result.paidUsd,
        paymentMethod: result.paymentMethod,
        status: result.status,
        note: result.note,
        customerId: result.customerId,
        customerName: result.name,
        customerPhone: result.phone,
        customerPassport: result.passport,
        customerPhotoUrl: result.photoUrl,
        serviceFee: result.serviceFee,
      );
      if (!context.mounted) return;
      if (res.isOrder) {
        showMessage(context,
            'Buyurtma #${res.id} muvaffaqiyatli saqlandi. Avans: ${money(res.paid)}');
      } else {
        showMessage(
            context,
            'Savdo #${res.id} saqlandi. To‘landi: ${money(res.paid)}'
            '${res.debt > 0 ? ', nasiya: ${money(res.debt)}' : ''}');
      }
      onSold();
      await ReceiptDialog.show(context, res);
    } catch (e) {
      cart.restorePriceOverrides(savedPrices);
      if (context.mounted) showMessage(context, e.toString(), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<CartController>();
    final empty = cart.lines.isEmpty;
    final user = context.watch<AuthController?>()?.user;
    // Narxni o'zgartirish "Erkin chegirma berish" ruxsatiga bog'liq
    final canEditPrice = user == null ||
        RolePermissionsStore.instance.can(user.role, 'give_discount');
    final isCompact = MediaQuery.sizeOf(context).width < 500;
    return Container(
      padding: EdgeInsets.all(isCompact ? 14 : 20),
      decoration: _cardBox(radius: 24),
      child: Column(children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Savat',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                  const SizedBox(width: 8),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                    child: empty
                        ? const SizedBox.shrink(key: ValueKey('none'))
                        : Container(
                            key: ValueKey(cart.lines.length),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                                color: AppColors.greenSoft,
                                borderRadius: BorderRadius.circular(20)),
                            child: Text('${cart.lines.length}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.darkCard,
                                    fontSize: 11.5)),
                          ),
                  ),
                ],
              ),
              if (!empty)
                Tooltip(
                  message: 'Kutishga qo‘yish',
                  child: InkWell(
                    onTap: () {
                      cart.holdCurrentCart();
                      ScaffoldMessenger.of(context).hideCurrentSnackBar();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                              '⏸ 1-mijoz savati kutishga saqlandi. Yangi mijoz uchun savat tayyor!'),
                          backgroundColor: Color(0xFFD97706),
                          duration: Duration(seconds: 3),
                        ),
                      );
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.pause_circle_outline_rounded,
                              size: 16, color: Color(0xFFD97706)),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              isCompact ? 'Kutish' : 'Kutishga qo‘yish',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Color(0xFFD97706),
                                  fontWeight: FontWeight.w700,
                                  fontSize: 11.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              Tooltip(
                message: 'Savatni tozalash',
                child: InkWell(
                  onTap: empty ? null : cart.clear,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.delete_outline_rounded,
                            size: 16,
                            color: empty
                                ? context.mutedColor.withValues(alpha: 0.4)
                                : AppColors.muted),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            'Tozalash',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: empty
                                  ? context.mutedColor.withValues(alpha: 0.4)
                                  : AppColors.muted,
                              fontWeight: FontWeight.w600,
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (cart.heldCarts.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: context.isDark
                  ? const Color(0xFF281E10)
                  : const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: const Color(0xFFD97706).withValues(alpha: 0.35),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(Icons.pause_circle_filled_rounded,
                        size: 15, color: Color(0xFFD97706)),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Kutilayotgan mijozlar (${cart.heldCarts.length})',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFD97706),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Tiklash uchun bosing',
                      style: TextStyle(fontSize: 10, color: context.mutedColor),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final h in cart.heldCarts)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InkWell(
                            onTap: () {
                              cart.restoreHeldCart(h);
                              ScaffoldMessenger.of(context)
                                  .hideCurrentSnackBar();
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                      '✓ ${h.label} savati qayta tiklandi!'),
                                  backgroundColor: AppColors.green,
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            },
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: context.isDark
                                    ? const Color(0xFF382A14)
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: const Color(0xFFD97706)
                                      .withValues(alpha: 0.5),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${h.label} · ${money(h.total)} (${h.count})',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: context.inkColor,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  InkWell(
                                    onTap: () {
                                      cart.removeHeldCart(h);
                                      ScaffoldMessenger.of(context)
                                          .hideCurrentSnackBar();
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                              'Kutilayotgan savat o‘chirildi.'),
                                          duration: Duration(seconds: 2),
                                        ),
                                      );
                                    },
                                    child: Icon(Icons.close_rounded,
                                        size: 14, color: context.mutedColor),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        Expanded(
          child: empty
              ? const _EmptyState(
                  icon: Icons.shopping_cart_outlined,
                  title: 'Savat bo‘sh',
                  hint: 'Mahsulotni bosing yoki QR kodni kiriting')
              : ListView(children: [
                  for (final l in cart.lines)
                    _CartLineTile(
                      key: ObjectKey(l),
                      line: l,
                      onEdit: () => _editQty(context, l),
                      // Xizmat narxi "Toshga ishlov" oynasida belgilanadi
                      onEditPrice: canEditPrice && !l.product.isService
                          ? () => _editPrice(context, l)
                          : null,
                      onCutCalculator: () => _openCutCalculator(context, l),
                      onStoneService: () => _openStoneService(
                          context, l.product,
                          initialM2: l.quantity),
                    ),
                ]),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
              color: AppColors.darkCard,
              borderRadius: BorderRadius.circular(20)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Text('Jami',
                  style: TextStyle(color: Color(0xFFA9BDB0), fontSize: 13)),
              const Spacer(),
              Flexible(
                child: Text('${cart.lines.length} ta mahsulot',
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(color: Color(0xFFA9BDB0), fontSize: 12)),
              ),
            ]),
            if (cart.priceDiscount > 0) ...[
              const SizedBox(height: 4),
              Text('Chegirma: -${money(cart.priceDiscount)}',
                  style: const TextStyle(
                      color: Color(0xFFF87171),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700)),
            ],
            const SizedBox(height: 6),
            TweenAnimationBuilder<double>(
              tween: Tween<double>(end: cart.total),
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
              builder: (context, v, _) {
                final rate = context.watch<CurrencyController>().usdRate;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(money(v),
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 26,
                              fontWeight: FontWeight.w800)),
                    ),
                    if (v > 0 && Brand.usesUsd)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '≈ ${moneyUsd(v / (rate > 0 ? rate : 1))}',
                          style: const TextStyle(
                              color: AppColors.neonLime,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700),
                        ),
                      ),
                  ],
                );
              },
            ),
            if (cart.hasBelowCost) ...[
              const SizedBox(height: 8),
              const Text('⚠ Tannarxdan past narx bor — sotish bloklangan',
                  style: TextStyle(
                      color: Color(0xFFF87171),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700)),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: (empty || cart.busy || cart.hasBelowCost)
                    ? null
                    : () => _checkout(context),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.neonLime,
                  foregroundColor: AppColors.ink,
                  disabledBackgroundColor: const Color(0xFF22262B),
                  disabledForegroundColor: const Color(0xFF6B7280),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30)),
                ),
                icon: cart.busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppColors.ink))
                    : const Icon(Icons.payments_rounded, color: AppColors.ink),
                label: const Text('To‘lovni qabul qilish',
                    style:
                        TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _CartLineTile extends StatelessWidget {
  const _CartLineTile({
    super.key,
    required this.line,
    required this.onEdit,
    this.onEditPrice,
    this.onCutCalculator,
    this.onStoneService,
  });
  final CartLine line;
  final VoidCallback onEdit;
  final VoidCallback? onEditPrice;
  final VoidCallback? onCutCalculator;
  final VoidCallback? onStoneService;

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<CartController>();
    final l = line;
    final p = l.product;
    final short = !p.isService && l.baseQty > p.stock;
    final sub = l.inPachka
        ? '${money(l.unitPrice)} / ${_u(p.unit)}  ·  ${qty(l.baseQty)} ${_u(p.unit)} (${qty(l.quantity)} pachka)'
        : '${money(l.unitPrice)} / ${_u(p.unit)}${l.inDona ? '  ·  ${qty(l.baseQty)} ${_u(p.unit)}' : ''}';

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child:
            Transform.translate(offset: Offset((1 - t) * 24, 0), child: child),
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        decoration: BoxDecoration(
          color: context.cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              width: l.isPriceLowered || l.isPriceRaised ? 1.8 : 1.0,
              color: short || l.isPriceLowered || l.isBelowCost
                  ? AppColors.danger
                  : l.isPriceRaised
                      ? _priceUpColor
                      : context.borderColor.withOpacity(0.6)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            GestureDetector(
              onTap: () => showProductImagePreview(
                context,
                imageUrl: p.imageUrl,
                name: p.name,
                subtitle:
                    '${money(p.price)} / ${_u(p.unit)} • Savatda: ${qty(line.quantity)} ${_u(p.unit)}',
              ),
              child: ProductThumbnail(
                imageUrl: p.imageUrl,
                name: p.name,
                size: 38,
                borderRadius: 10,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        // Xizmat (kesish, faska, silliqlash...) ombor tovari emas
                        if (p.isService) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: AppColors.green.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: const Text('XIZMAT',
                                style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: AppColors.green)),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            p.isService ? 'Xizmat ko‘rsatish — ${p.name}' : p.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                                color: context.inkColor),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    // Tor ekranda sort belgisi keyingi qatorga tushadi
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          sub,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 12, color: context.subtextColor),
                        ),
                        if (p.sortLabel.isNotEmpty ||
                            (l.sort != null && l.sort!.isNotEmpty))
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: context.isDark
                                  ? const Color(0xFF332512)
                                  : const Color(0xFFFEF3C7),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              l.sort != null && l.sort!.isNotEmpty
                                  ? (l.sort == 'oliy'
                                      ? 'Oliy sort'
                                      : '${l.sort}-sort')
                                  : p.sortLabel,
                              style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFD97706)),
                            ),
                          ),
                      ],
                    ),
                    if (l.isPriceLowered || l.isPriceRaised) ...[
                      const SizedBox(height: 3),
                      Text(
                        l.isPriceLowered
                            ? 'Chegirma: -${money(l.priceDiscount)}  (${money(l.basePrice)} → ${money(l.manualPrice!)})'
                            : 'Narx oshirildi: ${money(l.basePrice)} → ${money(l.manualPrice!)}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: l.isPriceLowered
                              ? AppColors.danger
                              : _priceUpColor,
                        ),
                      ),
                    ],
                    if (l.cutSpec != null && l.cutSpec!.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        '✂️ ${l.cutSpec}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: context.isDark
                              ? AppColors.neonLime
                              : const Color(0xFF047857),
                        ),
                      ),
                    ],
                  ]),
            ),
            if (onEditPrice != null)
              IconButton(
                tooltip: 'Narxni o‘zgartirish',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                icon: Icon(Icons.edit_rounded,
                    size: 17,
                    color: l.isPriceLowered
                        ? AppColors.danger
                        : l.isPriceRaised
                            ? _priceUpColor
                            : context.subtextColor),
                onPressed: onEditPrice,
              ),
            IconButton(
              tooltip: 'Olib tashlash',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              icon: Icon(Icons.close_rounded,
                  size: 18, color: context.subtextColor),
              onPressed: () => cart.remove(l),
            ),
          ]),

          if (p.hasPachka) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('O‘lchov: ',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: context.subtextColor)),
                ChoiceChip(
                  label: const Text('m²', style: TextStyle(fontSize: 10.5)),
                  selected: !l.inPachka,
                  visualDensity: VisualDensity.compact,
                  onSelected: (sel) {
                    if (sel && l.inPachka) {
                      cart.update(l,
                          inPachka: false, quantity: _roundClean(l.baseQty));
                    }
                  },
                ),
                ChoiceChip(
                  label: Text(
                    'Pachka (${p.effectiveBoxM2 != null ? '${qty(p.effectiveBoxM2!)} m²' : ''})',
                    style: const TextStyle(fontSize: 10.5),
                  ),
                  selected: l.inPachka,
                  visualDensity: VisualDensity.compact,
                  onSelected: (sel) {
                    if (sel && !l.inPachka) {
                      final box = p.effectiveBoxM2 ?? 1.0;
                      final pQty =
                          (l.quantity <= 1.0) ? 1.0 : (l.quantity / box);
                      cart.update(l,
                          inPachka: true, quantity: _roundClean(pQty));
                    }
                  },
                ),
              ],
            ),
          ],

          // Toshga ishlov berish xizmatlari (faqat granit, keramogranit, kafel, marmar uchun)
          if (onStoneService != null && p.isStoneOrTile) ...[
            const SizedBox(height: 6),
            InkWell(
              onTap: onStoneService,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: context.borderColor.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: context.borderColor),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.design_services_rounded,
                      size: 13,
                      color: context.subtextColor,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        '✂️ Toshga ishlov',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: context.subtextColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],

          const SizedBox(height: 6),
          Row(children: [
            Material(
              color: context.isDark
                  ? const Color(0xFF242C38)
                  : const Color(0xFFEFF2F6),
              borderRadius: BorderRadius.circular(12),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                _StepBtn(
                    icon: Icons.remove_rounded,
                    onTap: () {
                      final q = l.quantity - 1;
                      if (q > 0) {
                        cart.update(l, quantity: q);
                      } else {
                        cart.remove(l);
                      }
                    }),
                InkWell(
                  onTap: onEdit,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Text(qty(l.quantity),
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            color: context.inkColor)),
                  ),
                ),
                _StepBtn(
                    icon: Icons.add_rounded,
                    onTap: () => cart.update(l, quantity: l.quantity + 1)),
              ]),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    money(l.lineTotal),
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: context.inkColor),
                  ),
                ),
              ),
            ),
          ]),
          if (l.isBelowCost)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('⚠ Narx tannarxdan past',
                  style: TextStyle(
                      color: AppColors.danger,
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
            ),
          if (short)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('⚠ Omborda yetarli emas',
                  style: TextStyle(
                      color: AppColors.danger,
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
            ),
        ]),
      ),
    );
  }
}

class _StepBtn extends StatelessWidget {
  const _StepBtn({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
            width: 32,
            height: 32,
            child: Icon(icon, size: 18, color: context.inkColor)),
      );
}

// ---------------------------------------------------------------------------
// To'lov oynasi
// ---------------------------------------------------------------------------

void applyCartDiscount(List<CartLine> lines, double discountAmount) {
  if (discountAmount <= 0 || lines.isEmpty) return;
  final originalTotal = lines.fold<double>(0, (sum, l) => sum + l.lineTotal);
  if (originalTotal <= 0 || discountAmount >= originalTotal) return;

  final targetTotal = (originalTotal - discountAmount).roundToDouble();
  final ratio = targetTotal / originalTotal;

  double allocated = 0;
  for (int i = 0; i < lines.length; i++) {
    final l = lines[i];
    final qty = l.baseQty > 0 ? l.baseQty : 1.0;
    if (i == lines.length - 1) {
      final remaining = (targetTotal - allocated).clamp(0, double.infinity);
      l.unitPriceOverride = remaining / qty;
    } else {
      final newPrice = l.unitPrice * ratio;
      l.unitPriceOverride = newPrice;
      allocated += (qty * newPrice);
    }
  }
}

class _CheckoutInput {
  final double paid;
  final double? currencyRate;
  final double? paidUzs;
  final double? paidUsd;
  final String status;
  final String paymentMethod;
  final String? bankAccount;
  final DateTime? debtDueDate;
  final String? note;
  final int? customerId;
  final String? name;
  final String? phone;
  final String? passport;
  final String? photoUrl;
  final double? discount;
  final double? serviceFee;

  _CheckoutInput({
    required this.paid,
    this.currencyRate,
    this.paidUzs,
    this.paidUsd,
    this.status = 'completed',
    this.paymentMethod = 'naqd',
    this.bankAccount,
    this.debtDueDate,
    this.note,
    this.customerId,
    this.name,
    this.phone,
    this.passport,
    this.photoUrl,
    this.discount,
    this.serviceFee,
  });
}

class _CheckoutDialog extends StatefulWidget {
  const _CheckoutDialog(
      {required this.total, this.priceDiscount = 0, this.lines = const []});
  final double total;
  final List<CartLine> lines;

  /// Qalamcha bilan berilgan chegirma; [total] undan keyingi summa.
  final double priceDiscount;
  @override
  State<_CheckoutDialog> createState() => _CheckoutDialogState();
}

class _CheckoutDialogState extends State<_CheckoutDialog> {
  late final _paidUzs =
      TextEditingController(text: widget.total.round().toString());
  final _paidUsd = TextEditingController(text: '0');
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _passport = TextEditingController();
  final _note = TextEditingController();
  final _bankAccountCtrl = TextEditingController();
  final _discountCtrl = TextEditingController();
  double _discountAmount = 0.0;
  bool _showDiscountInput = false;
  final _serviceCtrl = TextEditingController();
  final _serviceNoteCtrl = TextEditingController();
  double _serviceAmount = 0.0;
  bool _showServiceInput = false;
  String _paymentMethod = 'naqd'; // 'naqd', 'karta', 'bank'
  DateTime? _debtDueDate = DateTime.now().add(const Duration(days: 14));
  DateTime? _orderDeliveryDate = DateTime.now().add(const Duration(days: 3));
  String _orderDeliveryType = 'pickup'; // 'pickup' | 'delivery'
  int _returnDays = 14;
  late final _returnDaysCtrl = TextEditingController(text: '14');
  bool _isOrder = false;
  String? _photoUrl;
  int? _selectedCustomerId;
  List<Customer> _existingCustomers = [];
  bool _uploadingImage = false;
  String? _error;

  double get effectiveTotal =>
      (widget.total + _serviceAmount - _discountAmount)
          .clamp(0, double.infinity)
          .toDouble();

  @override
  void initState() {
    super.initState();
    _loadCustomers();
  }

  Future<void> _loadCustomers() async {
    try {
      final list =
          await context.read<AppRepositories>().customers.listCustomers();
      if (mounted) {
        setState(() {
          _existingCustomers = list;
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _paidUzs.dispose();
    _paidUsd.dispose();
    _name.dispose();
    _phone.dispose();
    _passport.dispose();
    _note.dispose();
    _returnDaysCtrl.dispose();
    _bankAccountCtrl.dispose();
    _discountCtrl.dispose();
    _serviceCtrl.dispose();
    _serviceNoteCtrl.dispose();
    super.dispose();
  }

  void _setService(double s) {
    setState(() {
      _serviceAmount = s < 0 ? 0.0 : s;
      if (_serviceAmount == 0) {
        _serviceCtrl.clear();
        _showServiceInput = false;
      } else {
        _serviceCtrl.text = _serviceAmount.round().toString();
      }
      _paidUzs.text = effectiveTotal.round().toString();
      _paidUsd.text = '0';
      _error = null;
    });
  }

  void _setDiscount(double d) {
    setState(() {
      _discountAmount = d.clamp(0, widget.total);
      if (_discountAmount == 0) {
        _discountCtrl.clear();
      } else {
        _discountCtrl.text = _discountAmount.round().toString();
      }
      _paidUzs.text = effectiveTotal.round().toString();
      _paidUsd.text = '0';
      _error = null;
    });
  }

  void _setPaidUzs(double v) {
    setState(() {
      _paidUzs.text = v.round().toString();
      _paidUsd.text = '0';
      _error = null;
    });
  }

  void _setPaidUsd(double v) {
    setState(() {
      _paidUsd.text = v.toStringAsFixed(2);
      _paidUzs.text = '0';
      _error = null;
    });
  }

  void _setSplit(double uzs, double usd) {
    setState(() {
      _paidUzs.text = uzs.round().toString();
      _paidUsd.text = usd.toStringAsFixed(2);
      _error = null;
    });
  }

  /// Bloklangan mijozga savdo qilib bo'lmaydi (server ham tekshiradi)
  String _blockedText(Customer c) =>
      '«${c.name}» mijozi bloklangan: unga savdo qilib bo‘lmaydi'
      '${c.blockedReason != null && c.blockedReason!.isNotEmpty ? ' (sabab: ${c.blockedReason})' : ''}.';

  /// Tanlangan yoki ismi/telefoni yozilgan mijoz bloklanganmi
  Customer? _blockedCustomer() {
    final name = _name.text.trim().toLowerCase();
    final phone = _phone.text.trim();
    for (final c in _existingCustomers) {
      if (!c.isBlocked) continue;
      if (_selectedCustomerId != null) {
        if (c.id == _selectedCustomerId) return c;
        continue;
      }
      if ((phone.isNotEmpty && c.phone == phone) ||
          (name.isNotEmpty && c.name.trim().toLowerCase() == name)) {
        return c;
      }
    }
    return null;
  }

  void _selectCustomer(Customer c) {
    if (c.isBlocked) {
      setState(() => _error = _blockedText(c));
      return;
    }
    setState(() {
      _selectedCustomerId = c.id;
      _name.text = c.name;
      _phone.text = c.phone ?? '';
      _passport.text = c.passport ?? '';
      _photoUrl = c.photoUrl;
      _error = null;
    });
  }

  void _clearCustomer() {
    setState(() {
      _selectedCustomerId = null;
      _name.clear();
      _phone.clear();
      _passport.clear();
      _photoUrl = null;
    });
  }

  Future<void> _pickImage(ImageSource source) async {
    final custRepo = context.read<AppRepositories>().customers;
    setState(() {
      _uploadingImage = true;
      _error = null;
    });
    try {
      final bytes = await pickOrCaptureCustomerImage(context, source);
      if (bytes == null || bytes.isEmpty) {
        if (mounted) setState(() => _uploadingImage = false);
        return;
      }

      String finalUrl;
      try {
        final decoded = img.decodeImage(Uint8List.fromList(bytes));
        if (decoded != null) {
          final resized = (decoded.width > 480 || decoded.height > 480)
              ? img.copyResize(decoded,
                  width: decoded.width >= decoded.height ? 480 : null,
                  height: decoded.height > decoded.width ? 480 : null)
              : decoded;
          final jpg = img.encodeJpg(resized, quality: 78);
          finalUrl = 'data:image/jpeg;base64,${base64Encode(jpg)}';
        } else {
          finalUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
        }
      } catch (_) {
        finalUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      }

      LocalImageStore.saveCustomerImage(
          _selectedCustomerId, finalUrl, _phone.text, _name.text);

      if (mounted) {
        setState(() {
          _photoUrl = finalUrl;
          _uploadingImage = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Rasm olishda xatolik: $e';
          _uploadingImage = false;
        });
      }
    }
  }

  void _ok() {
    final blocked = _blockedCustomer();
    if (blocked != null) {
      setState(() => _error = _blockedText(blocked));
      return;
    }
    final rate = context.read<CurrencyController>().usdRate;
    final paidUzsVal = (parseInput(_paidUzs.text) ?? 0.0).roundToDouble();
    final paidUsdVal = parseInput(_paidUsd.text) ?? 0.0;
    if (paidUzsVal < 0 || paidUsdVal < 0) {
      setState(() {
        _error = 'To‘lov manfiy bo‘lishi mumkin emas';
      });
      return;
    }
    final rawEquivalent = paidUzsVal + (paidUsdVal * rate);
    final totalEquivalent =
        paidUsdVal <= 0 ? rawEquivalent.roundToDouble() : rawEquivalent;
    final effTotal = effectiveTotal;
    if (_discountAmount > 0) {
      // Chegirma mahsulotlarga taqsimlanganda narx tannarxdan pastga tushmasin
      final discounted = [for (final l in widget.lines) l.copy()];
      applyCartDiscount(discounted, _discountAmount);
      final below = discounted.where((l) => l.isBelowCost);
      if (below.isNotEmpty) {
        setState(() {
          _error =
              'Chegirma juda katta: ${below.first.product.name} narxi tannarxdan pastga tushadi';
        });
        return;
      }
    }
    final debt =
        (effTotal - totalEquivalent).clamp(0, double.infinity).toDouble();
    if (_isOrder) {
      if (_name.text.trim().isEmpty) {
        setState(() {
          _error = 'Buyurtma uchun mijoz ismini kiritish shart';
        });
        return;
      }
    } else {
      if (debt > 0.5 && _name.text.trim().isEmpty) {
        setState(() {
          _error = 'Nasiya uchun mijoz ismini kiriting';
        });
        return;
      }
    }
    final effectivePaid = totalEquivalent > effTotal
        ? (paidUsdVal <= 0 ? effTotal.roundToDouble() : effTotal)
        : totalEquivalent;
    final combinedNote = StringBuffer();
    // Chekdagi chegirma = qalamcha bilan arzonlashtirilgan + shu oynada berilgan
    final totalDiscount = _discountAmount + widget.priceDiscount;
    if (totalDiscount >= 0.5) {
      combinedNote.write('[Chegirma: ${money(totalDiscount)}]');
    }
    if (_serviceAmount > 0) {
      final svcName = _serviceNoteCtrl.text.trim().isNotEmpty
          ? _serviceNoteCtrl.text.trim()
          : 'Qo‘shimcha xizmat';
      combinedNote.write(' [Xizmat ($svcName): +${money(_serviceAmount)}]');
    }
    combinedNote.write(' [Qaytarish: $_returnDays kun]');
    if (debt > 0.5 && _debtDueDate != null) {
      combinedNote.write(' [Nasiya muddati: ${formatDate(_debtDueDate!)}]');
    }
    if (_isOrder && _orderDeliveryDate != null) {
      combinedNote
          .write(' [Topshirish sanasi: ${formatDate(_orderDeliveryDate!)}]');
      combinedNote.write(
          ' [Topshirish turi: ${_orderDeliveryType == 'delivery' ? 'Yetkazib berish' : 'Olib ketish'}]');
    }
    if (_paymentMethod == 'bank' && _bankAccountCtrl.text.trim().isNotEmpty) {
      combinedNote.write(' [Hisob: ${_bankAccountCtrl.text.trim()}]');
    }
    if (_note.text.trim().isNotEmpty) {
      combinedNote.write(' ${_note.text.trim()}');
    }
    Navigator.pop(
      context,
      _CheckoutInput(
        paid: effectivePaid,
        currencyRate: rate,
        paidUzs: paidUzsVal,
        paidUsd: paidUsdVal,
        status: _isOrder ? 'order' : 'completed',
        paymentMethod: _paymentMethod,
        bankAccount: _bankAccountCtrl.text.trim().isNotEmpty
            ? _bankAccountCtrl.text.trim()
            : null,
        debtDueDate: debt > 0.5 ? _debtDueDate : null,
        note: combinedNote.toString().trim(),
        customerId: _selectedCustomerId,
        name: _name.text.trim().isNotEmpty ? _name.text.trim() : null,
        phone: _phone.text.trim().isNotEmpty ? _phone.text.trim() : null,
        passport:
            _passport.text.trim().isNotEmpty ? _passport.text.trim() : null,
        photoUrl: _photoUrl,
        discount: _discountAmount > 0 ? _discountAmount : null,
        serviceFee: _serviceAmount > 0 ? _serviceAmount : null,
      ),
    );
  }

  Widget _paymentMethodTab({
    required String id,
    required String label,
    required IconData icon,
  }) {
    final isSel = _paymentMethod == id;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => _paymentMethod = id),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSel
                ? (isDark ? AppColors.neonLime : AppColors.darkCard)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: isSel
                    ? (isDark ? AppColors.ink : Colors.white)
                    : Theme.of(context).hintColor,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSel ? FontWeight.w800 : FontWeight.w600,
                  color: isSel
                      ? (isDark ? AppColors.ink : Colors.white)
                      : Theme.of(context).textTheme.bodyMedium?.color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rate = context.watch<CurrencyController>().usdRate;
    final effTotal = effectiveTotal;
    final totalUsd = rate > 0 ? effTotal / rate : 0.0;
    final paidUzsVal = parseInput(_paidUzs.text) ?? 0.0;
    final paidUsdVal = parseInput(_paidUsd.text) ?? 0.0;
    final totalPaidEquivalent = paidUzsVal + (paidUsdVal * rate);
    final diff = totalPaidEquivalent - effTotal;
    final isOverpaid = diff > 0.5;
    final hasDebt = diff < -0.5;
    final debt = hasDebt ? -diff : 0.0;
    final change = isOverpaid ? diff : 0.0;

    return AlertDialog(
      backgroundColor: context.cardColor,
      surfaceTintColor: Colors.transparent,
      shape: _dialogShape,
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          _isOrder ? 'Buyurtma rasmiylashtirish' : 'To‘lovni qabul qilish',
          style: const TextStyle(
              fontSize: 14,
              color: AppColors.muted,
              fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 2),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          children: [
            Text(money(effTotal),
                style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: AppColors.green)),
            if (_discountAmount > 0 || widget.priceDiscount > 0)
              Text(
                '(${money(widget.total + widget.priceDiscount)})',
                style: const TextStyle(
                  fontSize: 15,
                  decoration: TextDecoration.lineThrough,
                  color: AppColors.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (Brand.usesUsd)
            Text('≈ ${moneyUsd(totalUsd)}',
                style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF10B981))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text('\$1 = ${money(rate)}',
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF10B981))),
            ),
          ],
        ),
      ]),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Savdo yoki Buyurtma tanlash
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: context.isDark
                        ? const Color(0xFF21262D)
                        : const Color(0xFFEFF2F6),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => setState(() {
                            _isOrder = false;
                            _error = null;
                            if (_paidUzs.text.isEmpty &&
                                _paidUsd.text.isEmpty) {
                              _paidUzs.text = effTotal.round().toString();
                            }
                          }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: !_isOrder
                                  ? (context.isDark
                                      ? AppColors.neonLime
                                      : AppColors.darkCard)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              'Darhol Sotuv',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: !_isOrder
                                    ? (context.isDark
                                        ? AppColors.ink
                                        : Colors.white)
                                    : context.inkColor,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => setState(() {
                            _isOrder = true;
                            _error = null;
                          }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: _isOrder
                                  ? (context.isDark
                                      ? AppColors.neonLime
                                      : AppColors.darkCard)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            alignment: Alignment.center,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.assignment_rounded,
                                  size: 15,
                                  color: _isOrder
                                      ? (context.isDark
                                          ? AppColors.ink
                                          : Colors.white)
                                      : context.inkColor,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                  'Buyurtma (Pre-order)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: _isOrder
                                        ? (context.isDark
                                            ? AppColors.ink
                                            : Colors.white)
                                        : context.inkColor,
                                  ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // To'lov turi (Naqd, Karta, Bank hisob raqami)
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: context.isDark
                        ? const Color(0xFF21262D)
                        : const Color(0xFFEFF2F6),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      _paymentMethodTab(
                        id: 'naqd',
                        label: 'Naqd',
                        icon: Icons.payments_rounded,
                      ),
                      _paymentMethodTab(
                        id: 'karta',
                        label: 'Karta',
                        icon: Icons.credit_card_rounded,
                      ),
                      _paymentMethodTab(
                        id: 'bank',
                        label: 'Bank hisobi',
                        icon: Icons.account_balance_rounded,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                if (_paymentMethod == 'bank') ...[
                  TextField(
                    controller: _bankAccountCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Bank hisob raqami / To‘lov topshirig‘i',
                      hintText: '20208000... yoki to‘lov hujjati raqami',
                      prefixIcon: Icon(Icons.account_balance_rounded, size: 18),
                      helperText:
                          'Bank o‘tkazmasi (perechisleniye) uchun hisob raqam',
                      helperStyle:
                          TextStyle(fontSize: 10.5, color: AppColors.muted),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],

                // To'lov kiritish (So'm va Dollar ikkalasi ham mavjud)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _paidUzs,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: InputDecoration(
                          labelText:
                              _isOrder ? 'Avans (So‘m)' : 'To‘lov (So‘m)',
                          prefixIcon:
                              const Icon(Icons.payments_outlined, size: 20),
                        ),
                        onChanged: (_) => setState(() => _error = null),
                      ),
                    ),
                    if (Brand.usesUsd) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _paidUsd,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          labelText:
                              _isOrder ? 'Avans (\$ USD)' : 'To‘lov (\$ USD)',
                          prefixIcon: const Icon(Icons.attach_money_rounded,
                              size: 20, color: Color(0xFF10B981)),
                        ),
                        onChanged: (_) => setState(() => _error = null),
                      ),
                    ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),

                // Tezkor to'lov tugmalari: ikki ustunli to'r — «To'liq so'mda» va «To'liq dollarda» yonma-yon
                Builder(builder: (context) {
                  Widget quick(String label, VoidCallback onTap,
                          {IconData? icon, Color? iconColor}) =>
                      OutlinedButton(
                        onPressed: onTap,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 10),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                        // Tor ekranda uzun yozuv qatorga sig'ishi uchun kichrayadi
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (icon != null) ...[
                              Icon(icon, size: 16, color: iconColor),
                              const SizedBox(width: 6),
                            ],
                            Text(label),
                          ]),
                        ),
                      );
                  final buttons = <Widget>[
                    quick(_isOrder ? 'To‘liq avans (So‘m)' : 'To‘liq so‘mda',
                        () => _setPaidUzs(effTotal),
                        icon: Icons.payments_rounded),
                    if (Brand.usesUsd) ...[
                      quick(
                          _isOrder
                              ? 'To‘liq (\$ USD)'
                              : 'To‘liq dollarda (${moneyUsd(totalUsd)})',
                          () => _setPaidUsd(totalUsd),
                          icon: Icons.attach_money_rounded,
                          iconColor: const Color(0xFF10B981)),
                      quick('50% / 50% aralash',
                          () => _setSplit(effTotal / 2, (effTotal / 2) / rate)),
                    ],
                    quick(_isOrder ? 'Avanssiz (0)' : 'Hammasi nasiya',
                        () => _setSplit(0, 0)),
                  ];
                  return Column(children: [
                    for (var i = 0; i < buttons.length; i += 2)
                      Padding(
                        padding: EdgeInsets.only(
                            bottom: i + 2 < buttons.length ? 8 : 0),
                        child: Row(children: [
                          Expanded(child: buttons[i]),
                          const SizedBox(width: 8),
                          Expanded(
                              child: i + 1 < buttons.length
                                  ? buttons[i + 1]
                                  : const SizedBox()),
                        ]),
                      ),
                  ]);
                }),
                const SizedBox(height: 12),

                // Holat va hisob-kitob ko'rsatkichi
                if (_isOrder)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3B82F6).withOpacity(0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                          color: const Color(0xFF3B82F6).withOpacity(0.3)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.info_outline_rounded,
                            size: 20, color: Color(0xFF3B82F6)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Buyurtma holati',
                                style: TextStyle(
                                    fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Mahsulotlar ombordan topshirilganda yechiladi. Qabul qilingan avans: ${money(totalPaidEquivalent)} (≈ ${moneyUsd(totalPaidEquivalent / rate)}). Qoldiq: ${money(debt)}.',
                                style: TextStyle(
                                    fontSize: 11.5,
                                    color: context.inkColor,
                                    height: 1.3),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isOverpaid
                          ? const Color(0xFFE8F5E9)
                          : (hasDebt
                              ? const Color(0xFFFFF1DC)
                              : AppColors.greenSoft),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isOverpaid
                            ? const Color(0xFF4CAF50).withOpacity(0.3)
                            : (hasDebt
                                ? const Color(0xFFFFA000).withOpacity(0.3)
                                : Colors.transparent),
                      ),
                    ),
                    child: Row(children: [
                      Icon(
                        isOverpaid
                            ? Icons.price_check_rounded
                            : (hasDebt
                                ? Icons.schedule_rounded
                                : Icons.check_circle_rounded),
                        size: 20,
                        color: isOverpaid
                            ? const Color(0xFF2E7D32)
                            : (hasDebt
                                ? const Color(0xFFC77700)
                                : AppColors.green),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isOverpaid
                                  ? 'Qaytim berilishi kerak: ${money(change)}${Brand.usesUsd ? ' (≈ ${moneyUsd(change / rate)})' : ''}'
                                  : (hasDebt
                                      ? 'Nasiya (qarz): ${money(debt)}${Brand.usesUsd ? ' (≈ ${moneyUsd(debt / rate)})' : ''}'
                                      : 'To‘liq to‘landi (0 qoldiq)'),
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: isOverpaid
                                    ? const Color(0xFF1B5E20)
                                    : (hasDebt
                                        ? const Color(0xFFB45309)
                                        : AppColors.ink),
                              ),
                            ),
                            if (paidUsdVal > 0)
                              Text(
                                'To‘landi: ${money(paidUzsVal)} + ${moneyUsd(paidUsdVal)} (Jami: ${money(totalPaidEquivalent)})',
                                style: TextStyle(
                                    fontSize: 11, color: context.mutedColor),
                              ),
                          ],
                        ),
                      ),
                    ]),
                  ),
                const SizedBox(height: 14),

                // Nasiya qaytarilish sanasi (faqat to'lanmagan qoldiq / nasiya bo'lsa chiqadi)
                if (hasDebt) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: context.isDark
                          ? const Color(0xFF2D2415)
                          : const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                          color: const Color(0xFFF59E0B).withOpacity(0.4)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.event_available_rounded,
                                size: 18, color: Color(0xFFD97706)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _isOrder
                                    ? 'Qoldiq to‘lov (Nasiya) muddati:'
                                    : 'Nasiya qaytarilish sanasi:',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: context.inkColor,
                                ),
                              ),
                            ),
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () async {
                                final now = DateTime.now();
                                final picked = await showDatePicker(
                                  context: context,
                                  initialDate: _debtDueDate ??
                                      now.add(const Duration(days: 14)),
                                  firstDate: now,
                                  lastDate: now.add(const Duration(days: 730)),
                                );
                                if (picked != null) {
                                  setState(() => _debtDueDate = picked);
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color:
                                      const Color(0xFFD97706).withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                      color: const Color(0xFFD97706)
                                          .withOpacity(0.4)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.edit_calendar_rounded,
                                        size: 14, color: Color(0xFFD97706)),
                                    const SizedBox(width: 5),
                                    Text(
                                      _debtDueDate != null
                                          ? formatDate(_debtDueDate!)
                                          : 'Sanani tanlash',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFFD97706),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final d in [7, 14, 30, 60])
                              ChoiceChip(
                                label: Text('+$d kun',
                                    style: const TextStyle(fontSize: 11)),
                                selected: _debtDueDate != null &&
                                    (_debtDueDate!
                                                    .difference(DateTime.now())
                                                    .inDays -
                                                d)
                                            .abs() <=
                                        1,
                                onSelected: (sel) {
                                  if (sel) {
                                    setState(() {
                                      _debtDueDate =
                                          DateTime.now().add(Duration(days: d));
                                    });
                                  }
                                },
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // Buyurtmani olib ketish / topshirish sanasi va turi
                if (_isOrder) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: context.isDark
                          ? const Color(0xFF152233)
                          : const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                          color: const Color(0xFF3B82F6).withOpacity(0.4)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.local_shipping_rounded,
                                size: 18, color: Color(0xFF2563EB)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Mahsulotni olib ketish / topshirish sanasi:',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: context.inkColor,
                                ),
                              ),
                            ),
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () async {
                                final now = DateTime.now();
                                final picked = await showDatePicker(
                                  context: context,
                                  initialDate: _orderDeliveryDate ??
                                      now.add(const Duration(days: 3)),
                                  firstDate:
                                      DateTime(now.year, now.month, now.day),
                                  lastDate: now.add(const Duration(days: 730)),
                                  helpText:
                                      'Buyurtmani topshirish / olib ketish sanasi',
                                  cancelText: 'Bekor qilish',
                                  confirmText: 'Tanlash',
                                );
                                if (picked != null) {
                                  setState(() => _orderDeliveryDate = picked);
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color:
                                      const Color(0xFF2563EB).withOpacity(0.14),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                      color: const Color(0xFF2563EB)
                                          .withOpacity(0.4)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.edit_calendar_rounded,
                                        size: 14, color: Color(0xFF2563EB)),
                                    const SizedBox(width: 5),
                                    Text(
                                      _orderDeliveryDate != null
                                          ? formatDate(_orderDeliveryDate!)
                                          : 'Sanani tanlash',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF2563EB),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final item in [
                              (days: 0, label: 'Bugun'),
                              (days: 3, label: '+3 kun'),
                              (days: 7, label: '+7 kun'),
                              (days: 14, label: '+14 kun'),
                              (days: 30, label: '+30 kun'),
                            ])
                              ChoiceChip(
                                label: Text(item.label,
                                    style: const TextStyle(fontSize: 11)),
                                selected: _orderDeliveryDate != null &&
                                    DateTime(
                                            _orderDeliveryDate!.year,
                                            _orderDeliveryDate!.month,
                                            _orderDeliveryDate!.day) ==
                                        DateTime(
                                                DateTime.now().year,
                                                DateTime.now().month,
                                                DateTime.now().day)
                                            .add(Duration(days: item.days)),
                                onSelected: (sel) {
                                  if (sel) {
                                    final now = DateTime.now();
                                    setState(() {
                                      _orderDeliveryDate =
                                          DateTime(now.year, now.month, now.day)
                                              .add(Duration(days: item.days));
                                    });
                                  }
                                },
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: ChoiceChip(
                                label: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.storefront_rounded, size: 14),
                                    SizedBox(width: 4),
                                    Text('Olib ketadi',
                                        style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600)),
                                  ],
                                ),
                                selected: _orderDeliveryType == 'pickup',
                                onSelected: (sel) {
                                  if (sel)
                                    setState(
                                        () => _orderDeliveryType = 'pickup');
                                },
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ChoiceChip(
                                label: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.local_shipping_outlined,
                                        size: 14),
                                    SizedBox(width: 4),
                                    Text('Chiqarib yuborish',
                                        style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600)),
                                  ],
                                ),
                                selected: _orderDeliveryType == 'delivery',
                                onSelected: (sel) {
                                  if (sel)
                                    setState(
                                        () => _orderDeliveryType = 'delivery');
                                },
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _note,
                    decoration: const InputDecoration(
                      labelText: 'Buyurtma izohi (o‘lcham, manzil...)',
                      hintText: 'Masalan: 60x60 kesib tayyorlash, manzil...',
                      prefixIcon: Icon(Icons.event_note_rounded),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // Mahsulotni qaytarish muddati (uzog'i 30 kun)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: context.isDark
                        ? const Color(0xFF1E2822)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: context.borderColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.assignment_return_outlined,
                              size: 17, color: Color(0xFF10B981)),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              'Mahsulotni qaytarish muddati:',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: context.inkColor),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981).withOpacity(0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '$_returnDays kun',
                              style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF10B981)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final d in [3, 7, 14, 30])
                            ChoiceChip(
                              label: Text('$d kun',
                                  style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600)),
                              selected: _returnDays == d,
                              onSelected: (sel) {
                                if (sel) {
                                  setState(() {
                                    _returnDays = d;
                                    _returnDaysCtrl.text = d.toString();
                                  });
                                }
                              },
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                          SizedBox(
                            width: 90,
                            child: TextField(
                              controller: _returnDaysCtrl,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              decoration: InputDecoration(
                                hintText: 'kun',
                                suffixText: 'kun',
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 8),
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                              onChanged: (val) {
                                final n = int.tryParse(val.trim());
                                if (n != null) {
                                  final clamped =
                                      n.clamp(1, SaleResult.maxReturnDays);
                                  setState(() => _returnDays = clamped);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Mijoz ma'lumotlari sarlavhasi
                Row(
                  children: [
                    const Icon(Icons.person_outline_rounded,
                        size: 18, color: AppColors.muted),
                    const SizedBox(width: 6),
                    Text(
                      'Xaridor ma‘lumotlari',
                      style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: context.inkColor),
                    ),
                    const Spacer(),
                    if (_selectedCustomerId != null)
                      TextButton.icon(
                        onPressed: _clearCustomer,
                        icon: const Icon(Icons.person_add_rounded, size: 15),
                        label: const Text('Yangi mijoz',
                            style: TextStyle(fontSize: 11)),
                        style: TextButton.styleFrom(padding: EdgeInsets.zero),
                      ),
                  ],
                ),
                const SizedBox(height: 6),

                // Tanlangan doimiy mijoz kartasi
                if (_selectedCustomerId != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.green.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                          color: AppColors.green.withValues(alpha: 0.35)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle_rounded,
                            color: AppColors.green, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _name.text,
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                    color: context.inkColor),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Tanlangan mijoz • Xaridlar va chek ushbu mijozga saqlanadi',
                                style: TextStyle(
                                    fontSize: 11, color: context.mutedColor),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          tooltip: 'Boshqa mijoz tanlash',
                          onPressed: _clearCustomer,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ] else ...[
                  // Qidiruv bo'yicha topilgan mijozlar ro'yxati (tepada ko'rsatiladi)
                  Builder(
                    builder: (context) {
                      final nameQ = _name.text.trim().toLowerCase();
                      final phoneQ =
                          _phone.text.replaceAll(RegExp(r'[^0-9]'), '');

                      int scoreCustomer(Customer c, String nq, String pq) {
                        final name = c.name.toLowerCase().trim();
                        final phone =
                            (c.phone ?? '').replaceAll(RegExp(r'[^0-9]'), '');
                        int score = 0;

                        if (nq.isNotEmpty) {
                          if (name == nq) {
                            score += 1000; // Aniq to'liq mos kelish
                          } else if (name.startsWith(nq)) {
                            score +=
                                600; // Shu so'z bilan boshlanadi (eng o'xshashi birinchi chiqadi)
                          } else {
                            final words = name.split(RegExp(r'[\s_.-]+'));
                            if (words.any((w) => w.startsWith(nq))) {
                              score +=
                                  400; // Biror so'zi (ism/familiya) shu bilan boshlanadi
                            } else if (name.contains(nq)) {
                              score += 150; // Nomining biror joyida bor
                            }
                          }
                        }

                        if (pq.isNotEmpty && phone.isNotEmpty) {
                          if (phone == pq) {
                            score += 1000; // Telefon to'liq bir xil
                          } else if (phone.endsWith(pq) ||
                              phone.startsWith(pq)) {
                            score += 500; // Telefon oxiri yoki boshi mos
                          } else if (phone.contains(pq)) {
                            score += 200; // Telefon ichida bor
                          }
                        }

                        return score;
                      }

                      final scored = <({Customer customer, int score})>[];
                      if (nameQ.length >= 2 || phoneQ.length >= 3) {
                        for (final c in _existingCustomers) {
                          if (_selectedCustomerId != null &&
                              c.id == _selectedCustomerId) continue;
                          final s = scoreCustomer(c, nameQ, phoneQ);
                          if (s > 0) scored.add((customer: c, score: s));
                        }
                        scored.sort((a, b) {
                          final cmp = b.score.compareTo(a.score);
                          if (cmp != 0) return cmp;
                          return a.customer.name.compareTo(b.customer.name);
                        });
                      }
                      final matchingCustomers =
                          scored.map((e) => e.customer).toList();

                      if (matchingCustomers.isNotEmpty) {
                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: context.isDark
                                ? const Color(0xFF162319)
                                : const Color(0xFFF0FDF4),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                                color: AppColors.green.withValues(alpha: 0.4),
                                width: 1.2),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.person_search_rounded,
                                      size: 16, color: AppColors.green),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Mavjud mijozlar topildi (${matchingCustomers.length} ta):',
                                    style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.green),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxHeight: 140),
                                child: ListView.separated(
                                  shrinkWrap: true,
                                  itemCount: matchingCustomers.length,
                                  separatorBuilder: (_, __) => Divider(
                                      height: 8,
                                      color:
                                          context.borderColor.withOpacity(0.5)),
                                  itemBuilder: (context, i) {
                                    final c = matchingCustomers[i];
                                    final isTopMatch = i == 0;
                                    return InkWell(
                                      onTap: () => _selectCustomer(c),
                                      borderRadius: BorderRadius.circular(8),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 5),
                                        decoration: isTopMatch
                                            ? BoxDecoration(
                                                color: AppColors.green
                                                    .withValues(alpha: 0.08),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              )
                                            : null,
                                        child: Row(
                                          children: [
                                            CircleAvatar(
                                              radius: 14,
                                              backgroundColor: isTopMatch
                                                  ? AppColors.green
                                                  : AppColors.green
                                                      .withValues(alpha: 0.15),
                                              child: Text(
                                                c.name.isNotEmpty
                                                    ? c.name[0].toUpperCase()
                                                    : '?',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800,
                                                  color: isTopMatch
                                                      ? Colors.white
                                                      : AppColors.green,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Flexible(
                                                        child: Text(
                                                          c.name,
                                                          style: TextStyle(
                                                            fontSize: 12.5,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color: context
                                                                .inkColor,
                                                          ),
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                        ),
                                                      ),
                                                      if (isTopMatch) ...[
                                                        const SizedBox(
                                                            width: 6),
                                                        Container(
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                                  horizontal: 5,
                                                                  vertical: 1),
                                                          decoration:
                                                              BoxDecoration(
                                                            color: AppColors
                                                                .green
                                                                .withValues(
                                                                    alpha:
                                                                        0.18),
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        4),
                                                          ),
                                                          child: const Text(
                                                            'Eng mos',
                                                            style: TextStyle(
                                                              fontSize: 9.5,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w800,
                                                              color: AppColors
                                                                  .green,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                  if (c.phone != null &&
                                                      c.phone!.isNotEmpty)
                                                    Text(c.phone!,
                                                        style: TextStyle(
                                                            fontSize: 10.5,
                                                            color: context
                                                                .mutedColor)),
                                                ],
                                              ),
                                            ),
                                            if (c.totalDebt > 0.01)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFEF4444)
                                                      .withOpacity(0.12),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                    'Qarzi: ${money(c.totalDebt)}',
                                                    style: const TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color:
                                                            Color(0xFFEF4444))),
                                              ),
                                            const SizedBox(width: 4),
                                            const Icon(
                                                Icons.arrow_forward_ios_rounded,
                                                size: 11,
                                                color: AppColors.muted),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        );
                      } else if (nameQ.isEmpty &&
                          phoneQ.isEmpty &&
                          _existingCustomers.isNotEmpty) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: SizedBox(
                            height: 34,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: _existingCustomers.take(8).length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 6),
                              itemBuilder: (_, i) {
                                final c = _existingCustomers[i];
                                return ActionChip(
                                  avatar: const Icon(
                                      Icons.person_outline_rounded,
                                      size: 14),
                                  label: Text(c.name,
                                      style: const TextStyle(fontSize: 11)),
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 4),
                                  onPressed: () => _selectCustomer(c),
                                );
                              },
                            ),
                          ),
                        );
                      }
                      return const SizedBox.shrink();
                    },
                  ),
                ],

                // Ism
                TextField(
                  controller: _name,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: hasDebt
                        ? 'Mijoz Ism-Familiyasi * (Nasiya uchun majburiy)'
                        : 'Mijoz Ism-Familiyasi',
                    hintText: 'Masalan: Rustam Karimov',
                    prefixIcon: const Icon(Icons.person_rounded, size: 18),
                    helperText:
                        'Mijoz nomi kiritilsa, xaridlar uning profiliga avtomatik saqlanadi',
                    helperStyle:
                        const TextStyle(fontSize: 10.5, color: AppColors.muted),
                  ),
                ),
                const SizedBox(height: 10),

                // Telefon
                TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Telefon raqami',
                    hintText: '+998 90 123 45 67',
                    prefixIcon: Icon(Icons.phone_rounded, size: 18),
                  ),
                ),
                const SizedBox(height: 10),

                // Pasport / Mijoz fotosurati qismi
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: context.isDark
                        ? const Color(0xFF1E2822)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: context.borderColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.camera_alt_outlined,
                              size: 16, color: AppColors.muted),
                          const SizedBox(width: 6),
                          Text(
                            'Pasport / Mijoz surati',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: context.inkColor),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (_photoUrl != null && _photoUrl!.isNotEmpty) ...[
                        Row(
                          children: [
                            GestureDetector(
                              onTap: () => showProductImagePreview(
                                context,
                                imageUrl: _photoUrl,
                                name: _name.text.isNotEmpty
                                    ? _name.text
                                    : 'Xaridor surati',
                                subtitle:
                                    'Pasport: ${_passport.text.isNotEmpty ? _passport.text : 'Yo‘q'}',
                              ),
                              child: ProductThumbnail(
                                imageUrl: _photoUrl,
                                name: _name.text,
                                size: 64,
                                borderRadius: 14,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Rasm saqlandi',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                          color: AppColors.green)),
                                  const SizedBox(height: 2),
                                  const Text(
                                      'To‘liq ko‘rish uchun rasmni bosing',
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: AppColors.muted)),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      InkWell(
                                        onTap: () =>
                                            _pickImage(ImageSource.camera),
                                        child: const Text('Qayta olish',
                                            style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.green)),
                                      ),
                                      const SizedBox(width: 14),
                                      InkWell(
                                        onTap: () =>
                                            setState(() => _photoUrl = null),
                                        child: const Text('O‘chirish',
                                            style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.danger)),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ] else ...[
                        if (_uploadingImage)
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.all(12),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2)),
                                  SizedBox(width: 10),
                                  Text('Rasm yuklanmoqda...',
                                      style: TextStyle(fontSize: 12)),
                                ],
                              ),
                            ),
                          )
                        else
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () =>
                                      _pickImage(ImageSource.camera),
                                  icon: const Icon(Icons.photo_camera_rounded,
                                      size: 16),
                                  label: const Text('Kamera',
                                      style: TextStyle(fontSize: 12)),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(12)),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () =>
                                      _pickImage(ImageSource.gallery),
                                  icon: const Icon(Icons.photo_library_rounded,
                                      size: 16),
                                  label: const Text('Galereya',
                                      style: TextStyle(fontSize: 12)),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(12)),
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Chegirma oynasi (eng pastda joylashtirildi)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _discountAmount > 0
                        ? const Color(0xFFEF4444).withOpacity(0.08)
                        : (context.isDark
                            ? const Color(0xFF1E2822)
                            : const Color(0xFFF8FAFC)),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: _discountAmount > 0
                          ? const Color(0xFFEF4444).withOpacity(0.35)
                          : context.borderColor,
                      width: _discountAmount > 0 ? 1.4 : 1.0,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEF4444).withOpacity(0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.discount_rounded,
                                size: 16, color: Color(0xFFEF4444)),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Chegirma (Mijozga o‘tib berish)',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: context.inkColor,
                                  ),
                                ),
                                if (widget.priceDiscount > 0)
                                  Text(
                                    'Mahsulot narxidan: -${money(widget.priceDiscount)}'
                                    '${_discountAmount > 0 ? ' | Umumiy chegirma: -${money(_discountAmount + widget.priceDiscount)}' : ''}',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Color(0xFFEF4444),
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                Text(
                                  _discountAmount > 0
                                      ? 'Chegirma: -${money(_discountAmount)} | To‘lanadigan: ${money(effTotal)}'
                                      : 'Mahsulot summasidan kamaytirib berish',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: _discountAmount > 0
                                        ? const Color(0xFFEF4444)
                                        : context.mutedColor,
                                    fontWeight: _discountAmount > 0
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_showDiscountInput || _discountAmount > 0)
                            IconButton(
                              icon: const Icon(Icons.close_rounded,
                                  size: 18, color: Color(0xFFEF4444)),
                              tooltip: 'Yopish / bekor qilish',
                              onPressed: () {
                                _setDiscount(0);
                                setState(() => _showDiscountInput = false);
                              },
                            )
                          else
                            ElevatedButton.icon(
                              onPressed: () {
                                setState(() => _showDiscountInput = true);
                              },
                              icon: const Icon(Icons.add_rounded, size: 16),
                              label: const Text('Chegirma',
                                  style: TextStyle(fontSize: 12)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor:
                                    const Color(0xFFEF4444).withOpacity(0.12),
                                foregroundColor: const Color(0xFFEF4444),
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                        ],
                      ),
                      if (_showDiscountInput || _discountAmount > 0) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _discountCtrl,
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly
                                ],
                                decoration: InputDecoration(
                                  labelText: 'Chegirma summasi (so‘m)',
                                  hintText: 'Masalan: 50 000',
                                  prefixIcon: const Icon(
                                      Icons.local_offer_rounded,
                                      size: 18,
                                      color: Color(0xFFEF4444)),
                                  suffixText: 'so‘m',
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 10),
                                ),
                                onChanged: (val) {
                                  final parsed = parseInput(val) ?? 0.0;
                                  setState(() {
                                    _discountAmount =
                                        parsed.clamp(0, widget.total);
                                    _paidUzs.text =
                                        effectiveTotal.round().toString();
                                    _paidUsd.text = '0';
                                    _error = null;
                                  });
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        // Tezkor chegirma tugmalari
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final d in [5000, 10000, 20000, 50000, 100000])
                              if (d < widget.total)
                                ActionChip(
                                  label: Text('-${money(d.toDouble())}',
                                      style: const TextStyle(fontSize: 11)),
                                  onPressed: () => _setDiscount(d.toDouble()),
                                ),
                            for (final pct in [3, 5, 10]) ...[
                              ActionChip(
                                label: Text('-$pct%',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700)),
                                onPressed: () {
                                  final disc = (widget.total * pct / 100)
                                      .roundToDouble();
                                  _setDiscount(disc);
                                },
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 10),
                // Qo'shimcha xizmatlar bo'limi
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _serviceAmount > 0
                        ? const Color(0xFF0EA5E9).withOpacity(0.08)
                        : (context.isDark
                            ? const Color(0xFF1A2229)
                            : const Color(0xFFF8FAFC)),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _serviceAmount > 0
                          ? const Color(0xFF0EA5E9).withOpacity(0.4)
                          : context.borderColor,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.handyman_rounded,
                              size: 18,
                              color: _serviceAmount > 0
                                  ? const Color(0xFF0284C7)
                                  : context.subtextColor),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Qo‘shimcha xizmatlar',
                                  style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13),
                                ),
                                Text(
                                  _serviceAmount > 0
                                      ? 'Xizmat: +${money(_serviceAmount)} | Jami: ${money(effTotal)}'
                                      : 'Yetkazib berish, yuklash yoki boshqa xizmat summasi',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: _serviceAmount > 0
                                        ? const Color(0xFF0284C7)
                                        : context.mutedColor,
                                    fontWeight: _serviceAmount > 0
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_showServiceInput || _serviceAmount > 0)
                            IconButton(
                              icon: const Icon(Icons.close_rounded,
                                  size: 18, color: Color(0xFF0284C7)),
                              tooltip: 'Yopish / bekor qilish',
                              onPressed: () {
                                _setService(0);
                                _serviceNoteCtrl.clear();
                                setState(() => _showServiceInput = false);
                              },
                            )
                          else
                            ElevatedButton.icon(
                              onPressed: () {
                                setState(() => _showServiceInput = true);
                              },
                              icon: const Icon(Icons.add_rounded, size: 16),
                              label: const Text('Xizmatlar',
                                  style: TextStyle(fontSize: 12)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor:
                                    const Color(0xFF0EA5E9).withOpacity(0.12),
                                foregroundColor: const Color(0xFF0284C7),
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                        ],
                      ),
                      if (_showServiceInput || _serviceAmount > 0) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: _serviceCtrl,
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly
                                ],
                                decoration: const InputDecoration(
                                  labelText: 'Xizmat summasi (so‘m)',
                                  hintText: 'Masalan: 50 000',
                                  prefixIcon: Icon(Icons.handyman_rounded,
                                      size: 18, color: Color(0xFF0284C7)),
                                  suffixText: 'so‘m',
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 10),
                                ),
                                onChanged: (val) {
                                  final parsed = parseInput(val) ?? 0.0;
                                  setState(() {
                                    _serviceAmount = parsed < 0 ? 0.0 : parsed;
                                    _paidUzs.text =
                                        effectiveTotal.round().toString();
                                    _paidUsd.text = '0';
                                    _error = null;
                                  });
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: TextField(
                                controller: _serviceNoteCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Izoh (ixtiyoriy)',
                                  hintText: 'Dostavka / Kesish',
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 10),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final s in [20000, 50000, 100000, 200000])
                              ActionChip(
                                label: Text('+${money(s.toDouble())}',
                                    style: const TextStyle(fontSize: 11)),
                                onPressed: () => _setService(s.toDouble()),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(_error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 12,
                            fontWeight: FontWeight.w600)),
                  ),
              ]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Bekor'),
        ),
        FilledButton.icon(
          onPressed: _ok,
          style: FilledButton.styleFrom(
            backgroundColor: _isOrder
                ? (context.isDark
                    ? AppColors.neonLime
                    : const Color(0xFF2563EB))
                : (context.isDark ? AppColors.neonLime : AppColors.darkCard),
            foregroundColor: _isOrder
                ? (context.isDark ? AppColors.ink : Colors.white)
                : (context.isDark ? AppColors.ink : Colors.white),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          ),
          icon: Icon(
              _isOrder
                  ? Icons.assignment_turned_in_rounded
                  : Icons.check_circle_rounded,
              size: 18),
          label: Text(
            _isOrder ? 'Buyurtmani saqlash' : 'Tasdiqlash',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Windows / Katta ekranlar uchun USB Skaner dialogi (F2)
// ---------------------------------------------------------------------------

class _DesktopQrScannerDialog extends StatefulWidget {
  const _DesktopQrScannerDialog({required this.onCartUpdated});
  final VoidCallback onCartUpdated;

  @override
  State<_DesktopQrScannerDialog> createState() =>
      _DesktopQrScannerDialogState();
}

class _DesktopQrScannerDialogState extends State<_DesktopQrScannerDialog> {
  final _inputCtrl = TextEditingController();
  final _focusNode = FocusNode();

  String? _statusMessage;
  bool _isError = false;
  Product? _lastProduct;
  double _lastQty = 1.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _processCode(String rawCode) async {
    final code = rawCode.trim();
    if (code.isEmpty) return;

    if (isReceiptQr(code)) {
      final saleId = extractSaleId(code);
      if (saleId != null) {
        try {
          final sales =
              await context.read<AppRepositories>().sales.listSales(limit: 500);
          final matched = sales.where((s) => s.id == saleId).firstOrNull;
          if (matched != null && mounted) {
            HapticFeedback.mediumImpact();
            SystemSound.play(SystemSoundType.click);
            _inputCtrl.clear();
            await ReceiptDialog.show(context, matched);
            return;
          }
        } catch (_) {}
      }
    }

    try {
      final repo = context.read<AppRepositories>().products;
      final p = await repo.findByCode(code);
      if (!mounted) return;

      if (p != null) {
        HapticFeedback.mediumImpact();
        SystemSound.play(SystemSoundType.click);

        context.read<CartController>().add(p, quantity: 1);
        widget.onCartUpdated();

        setState(() {
          _isError = false;
          _statusMessage = '“${p.name}” savatga qo‘shildi (+1 ${_u(p.unit)})';
          _lastProduct = p;
          _lastQty = 1.0;
          _inputCtrl.clear();
        });
        _focusNode.requestFocus();
      } else {
        HapticFeedback.vibrate();
        setState(() {
          _isError = true;
          _statusMessage =
              'Kod o‘qildi: "$code" (Bazada bu kodga ega mahsulot topilmadi)';
        });
        _focusNode.requestFocus();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isError = true;
          _statusMessage = 'Xatolik: $e';
        });
      }
    }
  }

  void _updateLastQty(double delta) {
    if (_lastProduct == null) return;
    final cart = context.read<CartController>();
    final p = _lastProduct!;

    if (delta > 0) {
      cart.add(p, quantity: delta);
      setState(() {
        _lastQty += delta;
      });
    } else if (delta < 0) {
      final existing = cart.lines.where((l) => l.product.id == p.id);
      if (existing.isNotEmpty) {
        final l = existing.first;
        if (l.quantity + delta > 0.001) {
          cart.update(l, quantity: l.quantity + delta);
          setState(() {
            _lastQty += delta;
          });
        } else {
          cart.remove(l);
          setState(() {
            _lastProduct = null;
            _lastQty = 1.0;
          });
        }
      }
    }
    widget.onCartUpdated();
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<CartController>();

    return Dialog(
      backgroundColor: context.dialogBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: context.isDark
                          ? const Color(0xFF132D21)
                          : AppColors.greenSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.qr_code_scanner_rounded,
                        color: AppColors.green, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'QR / Barkod skaneri',
                          style: TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          'USB skaner yoki kod kiritish (F2)',
                          style: TextStyle(
                              fontSize: 12, color: context.mutedColor),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: context.isDark
                      ? const Color(0xFF0F1A24)
                      : const Color(0xFFF1F6FB),
                  borderRadius: BorderRadius.circular(14),
                  border:
                      Border.all(color: AppColors.info.withValues(alpha: 0.3)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.usb_rounded, color: AppColors.info, size: 20),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'USB 2D / Lazer skaner tayyor. Shtrix-kod yoki QR kodni skanerlang',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: TextField(
                        controller: _inputCtrl,
                        focusNode: _focusNode,
                        textInputAction: TextInputAction.done,
                        style: TextStyle(
                            fontSize: 13,
                            color: context.inkColor,
                            fontWeight: FontWeight.w600),
                        textAlignVertical: TextAlignVertical.center,
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: context.cardColor,
                          hintText:
                              'Skanerlang yoki kod yozing (masalan: STX-ANGOLA)...',
                          hintStyle: const TextStyle(
                              fontSize: 12, color: AppColors.muted),
                          prefixIcon: const Icon(Icons.qr_code_rounded,
                              size: 20, color: AppColors.muted),
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 14),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(30),
                              borderSide:
                                  BorderSide(color: context.borderColor)),
                        ),
                        onSubmitted: _processCode,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    height: 44,
                    child: FilledButton.icon(
                      onPressed: () => _processCode(_inputCtrl.text),
                      icon:
                          const Icon(Icons.add_shopping_cart_rounded, size: 17),
                      label: const Text('Qo‘shish',
                          style: TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 12.5)),
                      style: FilledButton.styleFrom(
                        backgroundColor: context.isDark
                            ? AppColors.neonLime
                            : AppColors.darkCard,
                        foregroundColor:
                            context.isDark ? AppColors.ink : Colors.white,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30)),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                      ),
                    ),
                  ),
                ],
              ),
              if (_statusMessage != null && _isError) ...[
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: context.isDark
                        ? const Color(0xFF331616)
                        : const Color(0xFFFCE4E3),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: AppColors.danger.withValues(alpha: 0.5)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded,
                          size: 18, color: AppColors.danger),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _statusMessage!,
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.danger),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_lastProduct != null) ...[
                const SizedBox(height: 14),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.check_circle_rounded,
                            size: 14, color: AppColors.green),
                        SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            'Oxirgi skanerlangan mahsulot',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppColors.green),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: context.isDark
                            ? const Color(0xFF132D21)
                            : const Color(0xFFF0FDF4),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: (context.isDark
                                  ? AppColors.greenBright
                                  : AppColors.green)
                              .withValues(alpha: 0.4),
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: context.isDark
                                  ? const Color(0xFF0C2016)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              _lastProduct!.name.isNotEmpty
                                  ? _lastProduct!.name[0].toUpperCase()
                                  : '?',
                              style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.green),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _lastProduct!.name,
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${money(_lastProduct!.price)} / ${_u(_lastProduct!.unit)} • Qoldiq: ${qty(_lastProduct!.stock)} ${_u(_lastProduct!.unit)}',
                                  style: const TextStyle(
                                      fontSize: 11, color: AppColors.muted),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            decoration: BoxDecoration(
                              color: context.isDark
                                  ? const Color(0xFF0E2218)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: context.borderColor),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.remove_rounded,
                                      size: 16),
                                  padding: const EdgeInsets.all(4),
                                  constraints: const BoxConstraints(),
                                  splashRadius: 14,
                                  onPressed: () => _updateLastQty(-1),
                                ),
                                Padding(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 6),
                                  child: Text(
                                    qty(_lastQty),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.add_rounded, size: 16),
                                  padding: const EdgeInsets.all(4),
                                  constraints: const BoxConstraints(),
                                  splashRadius: 14,
                                  onPressed: () => _updateLastQty(1),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      cart.lines.isNotEmpty
                          ? 'Savatda: ${cart.lines.length} ta tovar • ${money(cart.total)}'
                          : 'Savat bo‘sh',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: cart.lines.isNotEmpty
                            ? AppColors.green
                            : context.mutedColor,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: () => Navigator.pop(context),
                    style: FilledButton.styleFrom(
                      backgroundColor: context.isDark
                          ? AppColors.neonLime
                          : AppColors.darkCard,
                      foregroundColor:
                          context.isDark ? AppColors.ink : Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 10),
                    ),
                    child: const Text('Tayyor (Yopish)',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 13)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
