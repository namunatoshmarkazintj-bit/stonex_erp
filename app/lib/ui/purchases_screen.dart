import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/repositories.dart';
import '../domain/models.dart';
import '../state/auth_controller.dart';
import 'common.dart';
import 'products_screen.dart';

class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key});

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  late Future<List<StockMovementRecord>> _movementsFuture;
  late Future<List<Product>> _productsFuture;
  final _searchCtrl = TextEditingController();
  String _dateFilter = 'Barchasi';
  DateTimeRange? _customRange; // kalendardan tanlangan ixtiyoriy sana oralig'i

  static const _paidFilter = 'To‘langanlar';
  static const _debtRed = Color(0xFFDC2626);
  static const _paidGreen = Color(0xFF10B981);

  /// Qarzga olingan va to'liq to'langan xarid
  static bool _isPaidDebt(StockMovementRecord m) => m.isDebtPurchase && !m.hasOpenDebt;

  /// Hali to'lanmagan (yoki qisman to'langan) qarz
  static bool _isOpenDebt(StockMovementRecord m) => m.hasOpenDebt;

  static String _methodLabel(String? method) => switch (method) {
        'debt' => 'Qarz (Nasiya)',
        'bank' => 'Bank o‘tkazmasi',
        'card' => 'Karta',
        _ => 'Naqd pul',
      };

  static IconData _methodIcon(String? method) => switch (method) {
        'debt' => Icons.handshake_rounded,
        'bank' => Icons.account_balance_rounded,
        'card' => Icons.credit_card_rounded,
        _ => Icons.payments_rounded,
      };

  /// Kiritish maydoni uchun son: butun bo'lsa kasrsiz
  static String _numText(double v) =>
      (v - v.roundToDouble()).abs() < 0.005 ? v.round().toString() : v.toStringAsFixed(2);

  /// Eski xarid izohidan yetkazib beruvchi va to'lov qismlarini olib tashlash
  static String _cleanLegacyNote(String? note) {
    if (note == null) return '';
    final parts = note
        .split(' • ')
        .where((p) => p.isNotEmpty && !p.startsWith('Yetkazib beruvchi:') && !p.startsWith('To‘lov:'))
        .join(' • ');
    return parts.split(' [To‘landi:').first.trim();
  }

  StockRepository get _stockRepo => context.read<AppRepositories>().stock;
  ProductRepository get _productRepo => context.read<AppRepositories>().products;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _loadData() {
    setState(() {
      _movementsFuture = _stockRepo.movements();
      _productsFuture = _productRepo.list();
    });
  }

  bool _matchesDate(DateTime dt) {
    final range = _customRange;
    if (range != null) {
      final local = dt.toLocal();
      final day = DateTime(local.year, local.month, local.day);
      final start = DateTime(range.start.year, range.start.month, range.start.day);
      final end = DateTime(range.end.year, range.end.month, range.end.day);
      if (day.isBefore(start) || day.isAfter(end)) return false;
    }
    final now = DateTime.now();
    switch (_dateFilter) {
      case 'Bugun':
        return dt.year == now.year && dt.month == now.month && dt.day == now.day;
      case 'Shu hafta':
        final startOfWeek = now.subtract(Duration(days: now.weekday - 1));
        final zeroStart = DateTime(startOfWeek.year, startOfWeek.month, startOfWeek.day);
        return dt.isAfter(zeroStart);
      case 'Shu oy':
        return dt.year == now.year && dt.month == now.month;
      case 'Nasiyalar':
      case _paidFilter:
        return true;
      default:
        return true;
    }
  }

  static Widget _buildPaymentMethodCard({
    required BuildContext context,
    required String id,
    required String label,
    required IconData icon,
    required Color color,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final isDark = context.isDark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: isSelected
                ? color.withValues(alpha: isDark ? 0.22 : 0.12)
                : (isDark ? const Color(0xFF1E232B) : const Color(0xFFF8FAFC)),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected
                  ? color
                  : (isDark ? const Color(0xFF333A44) : const Color(0xFFE2E8F0)),
              width: isSelected ? 1.8 : 1.0,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: color.withValues(alpha: 0.2),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: isSelected
                      ? color.withValues(alpha: 0.25)
                      : (isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.04)),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  size: 16,
                  color: isSelected ? color : context.subtextColor,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                    color: isSelected
                        ? (isDark ? Colors.white : color)
                        : context.inkColor,
                  ),
                ),
              ),
              if (isSelected)
                Icon(
                  Icons.check_circle_rounded,
                  size: 16,
                  color: color,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openNewPurchaseDialog(List<Product> products) async {
    var currentProducts = List<Product>.from(products);
    if (currentProducts.isEmpty) {
      final created = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ProductDialog(repo: _productRepo, isPurchaseMode: true),
      );
      if (created != true || !mounted) return;
      currentProducts = await _productRepo.list();
      if (currentProducts.isEmpty || !mounted) return;
      if (currentProducts.any((p) => p.stock > 0)) {
        _loadData();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Yangi mahsulot xarid sifatida saqlandi')),
        );
        return;
      }
    }

    // Mahsulot foydalanuvchi o'zi tanlamaguncha tanlanmaydi
    Product? selected;
    final qtyCtrl = TextEditingController();
    final costCtrl = TextEditingController();
    final totalCtrl = TextEditingController();
    final supplierCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    String paymentMethod = 'cash';
    DateTime? debtDueDate = DateTime.now().add(const Duration(days: 30));
    bool inDona = false;
    bool inPachka = false;
    bool busy = false;
    String? errorText;
    // Bitta xaridda kiritilayotgan bir nechta mahsulot
    final lines = <_PurchaseLine>[];
    var savedAny = false;

    double calcBaseQty(double qVal) {
      final sel = selected;
      if (sel == null) return qVal;
      if (inPachka && sel.hasPachka) {
        return qVal * (sel.effectiveBoxM2 ?? 1.0);
      }
      if (inDona && sel.hasDona) {
        return qVal * (sel.effectiveDonaM2 ?? sel.donaM2 ?? 1.0);
      }
      return qVal;
    }

    void syncTotalFromCost() {
      final qVal = parseInput(qtyCtrl.text) ?? 0;
      final cVal = parseInput(costCtrl.text) ?? 0;
      final bQty = calcBaseQty(qVal);
      if (bQty > 0 && cVal > 0) {
        totalCtrl.text = (bQty * cVal).round().toString();
      } else {
        totalCtrl.clear();
      }
    }

    /// Formadagi mahsulotni ro'yxatga qo'shadi; xato bo'lsa matnini qaytaradi
    String? addCurrentTo(List<_PurchaseLine> target) {
      final sel = selected;
      if (sel == null) return 'Avval mahsulotni tanlang («Qidirish» tugmasi)';
      final qVal = parseInput(qtyCtrl.text);
      final cVal = parseInput(costCtrl.text);
      if (qVal == null || qVal <= 0) return 'Miqdorni to‘g‘ri kiriting';
      if (cVal == null || cVal < 0) return 'Xarid narxini to‘g‘ri kiriting';
      final unitLabel = (inPachka && sel.hasPachka)
          ? 'pachka'
          : ((inDona && sel.hasDona) ? 'dona' : sel.unit);
      target.add(_PurchaseLine(
        product: sel,
        enteredQty: qVal,
        enteredUnit: unitLabel,
        baseQty: calcBaseQty(qVal),
        unitCost: cVal,
      ));
      return null;
    }

    void resetEditor() {
      selected = null;
      qtyCtrl.clear();
      costCtrl.clear();
      totalCtrl.clear();
      inDona = false;
      inPachka = false;
    }

    void syncCostFromTotal() {
      final qVal = parseInput(qtyCtrl.text) ?? 0;
      final tVal = parseInput(totalCtrl.text) ?? 0;
      final bQty = calcBaseQty(qVal);
      if (bQty > 0 && tVal >= 0) {
        final unitCost = tVal / bQty;
        costCtrl.text = (unitCost - unitCost.roundToDouble()).abs() < 0.01
            ? unitCost.round().toString()
            : unitCost.toStringAsFixed(2);
      }
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final sel = selected;
          final q = parseInput(qtyCtrl.text) ?? 0;
          final c = parseInput(costCtrl.text) ?? 0;
          final bQty = calcBaseQty(q);
          final currentEst = parseInput(totalCtrl.text) ?? (bQty * c);
          final linesTotal = lines.fold<double>(0, (sum, l) => sum + l.total);
          final totalEst = linesTotal + currentEst;
          final pendingCount = lines.length + (q > 0 ? 1 : 0);

          return AlertDialog(
            backgroundColor: context.dialogBg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: Row(
              children: [
                const Icon(Icons.add_shopping_cart_rounded, color: AppColors.neonLime, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Yangi Xarid Kirimi',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: MediaQuery.sizeOf(context).width < 450 ? 16 : 18,
                    ),
                  ),
                ),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (errorText != null)
                      Container(
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.red.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.red.withOpacity(0.3)),
                        ),
                        child: Text(errorText!, style: const TextStyle(color: Colors.red, fontSize: 13)),
                      ),

                    // Shu xaridga qo'shilgan mahsulotlar
                    if (lines.isNotEmpty) ...[
                      Text(
                        'Qo‘shilgan mahsulotlar (${lines.length} ta)',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: context.subtextColor),
                      ),
                      const SizedBox(height: 6),
                      for (var i = 0; i < lines.length; i++)
                        Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                          decoration: BoxDecoration(
                            color: AppColors.greenSoft.withValues(alpha: context.isDark ? 0.12 : 0.6),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.green.withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            children: [
                              Text('${i + 1}.', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${lines[i].product.name}${lines[i].product.sortLabel.isNotEmpty ? ' · ${lines[i].product.sortLabel}' : ''}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: context.inkColor),
                                    ),
                                    Text(
                                      '${qty(lines[i].enteredQty)} ${lines[i].enteredUnit} × ${money(lines[i].unitCost)} = ${money(lines[i].total)}',
                                      style: TextStyle(fontSize: 11.5, color: context.subtextColor),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Olib tashlash',
                                icon: const Icon(Icons.close_rounded, size: 18, color: Colors.redAccent),
                                onPressed: busy ? null : () => setS(() => lines.removeAt(i)),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 6),
                    ],

                    // Mahsulot tanlash (Qidiruv oynali zamonaviy tanlov)
                    InkWell(
                      onTap: () async {
                        final prevIds = currentProducts.map((e) => e.id).toSet();
                        final chosen = await showDialog<Product>(
                          context: context,
                          builder: (c) => _PurchaseProductPickerDialog(
                            products: currentProducts,
                            current: sel,
                          ),
                        );
                        if (chosen != null) {
                          // Yangi mahsulot kirimi bilan yaratilgan: ro'yxat bo'sh bo'lsa oynani yopamiz
                          if (!prevIds.contains(chosen.id) && chosen.stock > 0) {
                            savedAny = true;
                            if (lines.isEmpty) {
                              if (ctx.mounted) Navigator.pop(ctx, true);
                              return;
                            }
                            setS(() {
                              currentProducts = [...currentProducts, chosen];
                              errorText = null;
                            });
                            if (ctx.mounted) showMessage(ctx, '«${chosen.name}» kirimi bilan saqlandi');
                            return;
                          }
                          setS(() {
                            if (!prevIds.contains(chosen.id)) {
                              currentProducts = [...currentProducts, chosen];
                            }
                            selected = chosen;
                            inDona = false;
                            inPachka = false;
                            if (chosen.costPrice > 0) {
                              costCtrl.text = chosen.costPrice.round().toString();
                            } else {
                              costCtrl.clear();
                            }
                            syncTotalFromCost();
                          });
                        }
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                        decoration: BoxDecoration(
                          color: context.isDark ? const Color(0xFF21262D) : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: context.borderColor),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: AppColors.greenSoft,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(Icons.inventory_2_rounded, color: AppColors.green, size: 20),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Xarid qilinayotgan tovar / xomashyo:',
                                    style: TextStyle(fontSize: 11, color: context.mutedColor, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    sel == null
                                        ? 'Mahsulot tanlanmagan — «Qidirish» ni bosing'
                                        : '${sel.name}${sel.sortLabel.isNotEmpty ? ' · ${sel.sortLabel}' : ''} (Hozir: ${sel.stock.toStringAsFixed(1)} ${sel.unit})',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: sel == null ? context.mutedColor : context.inkColor,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                              decoration: BoxDecoration(
                                color: context.isDark ? const Color(0xFF30363D) : const Color(0xFFF1F3F5),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.search_rounded, size: 14),
                                  SizedBox(width: 4),
                                  Text('Qidirish', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    // Ikki tugma teng kenglikda, yonma-yon
                    Row(
                      children: [
                      // Formadagi mahsulotni ro'yxatga qo'shib, keyingisini kiritish
                      Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                        onPressed: busy
                            ? null
                            : () => setS(() {
                                  final err = addCurrentTo(lines);
                                  errorText = err;
                                  if (err == null) resetEditor();
                                }),
                        icon: const Icon(Icons.playlist_add_rounded, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Mahsulot qo‘shish', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                        ),
                      ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                        onPressed: () async {
                          final prevIds = currentProducts.map((e) => e.id).toSet();
                          final saved = await showDialog<bool>(
                            context: context,
                            barrierDismissible: false,
                            builder: (_) => ProductDialog(
                              repo: _productRepo,
                              isPurchaseMode: true,
                            ),
                          );
                          if (saved == true) {
                            final fresh = await _productRepo.list();
                            if (fresh.isNotEmpty) {
                              final createdProd = fresh.firstWhere(
                                (p) => !prevIds.contains(p.id),
                                orElse: () => fresh.last,
                              );
                              if (createdProd.stock > 0) {
                                savedAny = true;
                                if (lines.isEmpty) {
                                  if (ctx.mounted) Navigator.pop(ctx, true);
                                  return;
                                }
                                setS(() => currentProducts = fresh);
                                if (ctx.mounted) showMessage(ctx, '«${createdProd.name}» kirimi bilan saqlandi');
                                return;
                              }
                              setS(() {
                                currentProducts = fresh;
                                selected = createdProd;
                                inDona = false;
                                inPachka = false;
                                if (createdProd.costPrice > 0) {
                                  costCtrl.text = createdProd.costPrice.round().toString();
                                } else {
                                  costCtrl.clear();
                                }
                                syncTotalFromCost();
                              });
                            }
                          }
                        },
                        icon: const Icon(Icons.add_box_outlined, size: 16),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Yangi mahsulot qo‘shish', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                        ),
                      ),
                      ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Miqdor va O'lchov
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: qtyCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              labelText: 'Miqdor (${inPachka ? 'pachka' : (inDona ? 'dona' : (sel?.unit ?? 'birlik'))})',
                              hintText: 'Masalan: 50',
                            ),
                            onChanged: (_) => setS(() => syncTotalFromCost()),
                          ),
                        ),
                        if (sel != null && sel.hasPachka) ...[
                          const SizedBox(width: 8),
                          FilterChip(
                            label: Text('pachka (${qty(sel.effectiveBoxM2 ?? 1)} m²)', style: const TextStyle(fontSize: 12)),
                            selected: inPachka,
                            onSelected: (v) => setS(() {
                              inPachka = v;
                              if (inPachka) inDona = false;
                              syncTotalFromCost();
                            }),
                          ),
                        ] else if (sel != null && sel.hasDona) ...[
                          const SizedBox(width: 8),
                          FilterChip(
                            label: const Text('dona', style: TextStyle(fontSize: 12)),
                            selected: inDona,
                            onSelected: (v) => setS(() {
                              inDona = v;
                              if (inDona) inPachka = false;
                              syncTotalFromCost();
                            }),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Xarid narxi (Tannarx) va Jami xarid summasi (ikkalasi ham tahrirlanadi)
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: costCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              labelText: '1 ${sel?.unit ?? 'birlik'} tannarxi',
                              hintText: '1 ${sel?.unit ?? 'birlik'} narxi',
                              suffixText: 'so‘m',
                            ),
                            onChanged: (_) => setS(() => syncTotalFromCost()),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: totalCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Jami xarid summasi',
                              hintText: 'Masalan: 5 000 000',
                              suffixText: 'so‘m',
                            ),
                            onChanged: (_) => setS(() => syncCostFromTotal()),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Jami xarid summasi va Qarz oynasi
                    if (totalEst > 0) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                              decoration: BoxDecoration(
                                color: AppColors.neonLime.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: AppColors.neonLime.withValues(alpha: 0.35)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.shopping_bag_outlined, size: 13, color: AppColors.neonLime),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Jami xarid:',
                                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 11, color: context.subtextColor),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      money(totalEst),
                                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: AppColors.neonLime),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (paymentMethod == 'debt') ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.45)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Row(
                                      children: [
                                        Icon(Icons.handshake_rounded, size: 13, color: Color(0xFFD97706)),
                                        SizedBox(width: 4),
                                        Text(
                                          'Qarz summasi:',
                                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 11, color: Color(0xFFD97706)),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        money(totalEst),
                                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: Color(0xFFD97706)),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],

                    // Yetkazib beruvchi / Ta'minotchi
                    TextField(
                      controller: supplierCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Yetkazib beruvchi (Ta‘minotchi)',
                        hintText: 'Masalan: Navoiy Marmar MCHJ, Xurshid aka',
                        prefixIcon: Icon(Icons.business_rounded, size: 20),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // To'lov turi tanlash (Zamonaviy stil)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.payments_outlined, size: 16, color: context.subtextColor),
                            const SizedBox(width: 6),
                            Text(
                              'To‘lov usuli:',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: context.inkColor,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: _buildPaymentMethodCard(
                                context: context,
                                id: 'cash',
                                label: 'Naqd pul',
                                icon: Icons.payments_rounded,
                                color: const Color(0xFF10B981),
                                isSelected: paymentMethod == 'cash',
                                onTap: () => setS(() => paymentMethod = 'cash'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildPaymentMethodCard(
                                context: context,
                                id: 'debt',
                                label: 'Qarz (Nasiya)',
                                icon: Icons.handshake_rounded,
                                color: const Color(0xFFF59E0B),
                                isSelected: paymentMethod == 'debt',
                                onTap: () => setS(() => paymentMethod = 'debt'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: _buildPaymentMethodCard(
                                context: context,
                                id: 'bank',
                                label: 'Bank o‘tkazmasi',
                                icon: Icons.account_balance_rounded,
                                color: const Color(0xFF0284C7),
                                isSelected: paymentMethod == 'bank',
                                onTap: () => setS(() => paymentMethod = 'bank'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildPaymentMethodCard(
                                context: context,
                                id: 'card',
                                label: 'Karta',
                                icon: Icons.credit_card_rounded,
                                color: const Color(0xFF8B5CF6),
                                isSelected: paymentMethod == 'card',
                                onTap: () => setS(() => paymentMethod = 'card'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Qarz qaytarilish sanasi (agar to'lov turi Qarz bo'lsa)
                    if (paymentMethod == 'debt') ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: context.isDark ? const Color(0xFF2B2211) : const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.45)),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFF59E0B).withValues(alpha: 0.08),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.event_available_rounded, size: 18, color: Color(0xFFD97706)),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Qarz qaytarilish sanasi:',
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
                                      initialDate: debtDueDate ?? now.add(const Duration(days: 30)),
                                      firstDate: now,
                                      lastDate: now.add(const Duration(days: 730)),
                                    );
                                    if (picked != null) {
                                      setS(() => debtDueDate = picked);
                                    }
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFD97706).withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: const Color(0xFFD97706).withValues(alpha: 0.4)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.edit_calendar_rounded, size: 14, color: Color(0xFFD97706)),
                                        const SizedBox(width: 5),
                                        Text(
                                          debtDueDate != null ? formatDate(debtDueDate!) : 'Sanani tanlash',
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
                                    label: Text(
                                      '+$d kun',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: (debtDueDate != null && (debtDueDate!.difference(DateTime.now()).inDays - d).abs() <= 1)
                                            ? Colors.white
                                            : context.inkColor,
                                      ),
                                    ),
                                    selected: debtDueDate != null &&
                                        (debtDueDate!.difference(DateTime.now()).inDays - d).abs() <= 1,
                                    selectedColor: const Color(0xFFD97706),
                                    backgroundColor: context.isDark ? const Color(0xFF1E232B) : Colors.white,
                                    side: BorderSide(
                                      color: (debtDueDate != null && (debtDueDate!.difference(DateTime.now()).inDays - d).abs() <= 1)
                                          ? const Color(0xFFD97706)
                                          : (context.isDark ? const Color(0xFF3B3322) : const Color(0xFFFDE68A)),
                                    ),
                                    onSelected: (sel) {
                                      if (sel) {
                                        setS(() {
                                          debtDueDate = DateTime.now().add(Duration(days: d));
                                        });
                                      }
                                    },
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    // Qo'shimcha izoh / Yuk xati
                    TextField(
                      controller: noteCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Hujjat raqami / Izoh',
                        hintText: 'Masalan: Yuk xati #4582, Toshkent omboriga',
                        prefixIcon: Icon(Icons.note_alt_rounded, size: 20),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx, false),
                child: const Text('Bekor qilish'),
              ),
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        // Ro'yxatdagilar + formada to'ldirilgan mahsulot
                        final toSave = [...lines];
                        if (qtyCtrl.text.trim().isNotEmpty || toSave.isEmpty) {
                          final err = addCurrentTo(toSave);
                          if (err != null) {
                            setS(() => errorText = err);
                            return;
                          }
                        }

                        setS(() {
                          busy = true;
                          errorText = null;
                        });

                        final freeNote = noteCtrl.text.trim();
                        final supplier = supplierCtrl.text.trim();

                        var savedCount = 0;
                        try {
                          for (final l in toSave) {
                            await _stockRepo.purchase(
                              productId: l.product.id,
                              quantity: l.baseQty,
                              unitCost: l.unitCost,
                              note: freeNote.isEmpty ? null : freeNote,
                              supplier: supplier.isEmpty ? null : supplier,
                              paymentMethod: paymentMethod,
                              dueDate: paymentMethod == 'debt' ? debtDueDate : null,
                            );
                            savedCount++;
                            savedAny = true;
                          }
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (e) {
                          // Saqlanganlar ro'yxatdan olinadi: qayta bosilganda ikki marta kirim bo'lmaydi
                          setS(() {
                            busy = false;
                            lines
                              ..clear()
                              ..addAll(toSave.skip(savedCount));
                            resetEditor();
                            final failed = toSave[savedCount].product.name;
                            errorText = savedCount > 0
                                ? '$savedCount ta mahsulot saqlandi. «$failed» saqlanmadi: $e'
                                : '«$failed» saqlanmadi: $e';
                          });
                        }
                      },
                style: FilledButton.styleFrom(backgroundColor: AppColors.neonLime, foregroundColor: AppColors.ink),
                child: busy
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(pendingCount > 1 ? 'Kirim qilish ($pendingCount ta)' : 'Kirim qilish',
                        style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          );
        },
      ),
    );

    if (ok == true && mounted) {
      showMessage(context, 'Xarid muvaffaqiyatli kirim qilindi');
      _loadData();
    } else if (savedAny && mounted) {
      _loadData();
    }
  }

  Future<void> _confirmClearAllPurchases(int count) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.dialogBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.redAccent, size: 24),
            SizedBox(width: 10),
            Text('Xaridlarni tozalash', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          ],
        ),
        content: Text(
          'Haqiqatan ham barcha $count ta xarid yozuvlarini o‘chirmoqchimisiz?\n\n'
          'Ushbu xaridlar orqali omborga kirim qilingan tovarlar miqdori ham ombor zaxirasidan bekor qilinadi.',
          style: const TextStyle(fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ha, tozalansin'),
          ),
        ],
      ),
    );

    if (ok == true && mounted) {
      try {
        await _stockRepo.cleanPurchases();
        if (mounted) {
          showMessage(context, 'Barcha xaridlar muvaffaqiyatli tozalandi');
          _loadData();
        }
      } catch (e) {
        if (mounted) {
          showMessage(context, 'Tozalashda xatolik: $e', error: true);
        }
      }
    }
  }

  Future<void> _confirmDeletePurchase(StockMovementRecord m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.dialogBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 24),
            SizedBox(width: 10),
            Text('Xaridni o‘chirish', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          ],
        ),
        content: Text(
          'Haqiqatan ham "${m.productName ?? 'Mahsulot'}" xarid yozuvini o‘chirmoqchimisiz?\n\n'
          'Ombor zaxirasidan ${m.qtyDelta.abs()} miqdor ayirib tashlanadi.',
          style: const TextStyle(fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('O‘chirish'),
          ),
        ],
      ),
    );

    if (ok == true && mounted) {
      try {
        await _stockRepo.deleteMovement(m.id);
        if (mounted) {
          showMessage(context, 'Xarid yozuvi o‘chirildi');
          _loadData();
        }
      } catch (e) {
        if (mounted) {
          showMessage(context, 'O‘chirishda xatolik: $e', error: true);
        }
      }
    }
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: _customRange ?? DateTimeRange(start: DateTime(now.year, now.month, 1), end: now),
      helpText: 'Sana oralig‘ini tanlang',
      saveText: 'Tanlash',
      cancelText: 'Bekor',
    );
    if (picked == null) return;
    setState(() {
      _customRange = picked;
      // Davr kalendardan olinadi; holat filtrlari (Nasiyalar / To'langanlar) saqlanadi
      if (_dateFilter == 'Bugun' || _dateFilter == 'Shu hafta' || _dateFilter == 'Shu oy') {
        _dateFilter = 'Barchasi';
      }
    });
  }

  Widget _sumRow(String label, double value, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: context.subtextColor))),
            Text(money(value), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: color)),
          ],
        ),
      );

  /// Qarzni to'lash: summa (qisman bo'lishi mumkin) va to'lov turi
  Future<void> _openPayDialog(StockMovementRecord m, String productName) async {
    final total = m.totalCost ?? 0;
    final paid = m.paidAmount ?? 0;
    final debt = m.debt ?? 0;
    final amountCtrl = TextEditingController(text: _numText(debt));
    String method = 'cash';
    String? errorText;
    bool busy = false;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final amount = parseInput(amountCtrl.text) ?? 0;
          final left = debt - amount;
          return AlertDialog(
            backgroundColor: context.dialogBg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            title: const Row(
              children: [
                Icon(Icons.payments_rounded, color: _paidGreen),
                SizedBox(width: 10),
                Text('Qarzni to‘lash', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(productName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                    const SizedBox(height: 8),
                    _sumRow('Xarid summasi', total),
                    _sumRow('To‘langan', paid, color: _paidGreen),
                    _sumRow('Qarz', debt, color: _debtRed),
                    const SizedBox(height: 14),
                    TextField(
                      controller: amountCtrl,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'To‘lov summasi', suffixText: 'so‘m'),
                      onChanged: (_) => setS(() => errorText = null),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: [
                        ActionChip(
                          label: const Text('Hammasi', style: TextStyle(fontSize: 12)),
                          onPressed: () => setS(() => amountCtrl.text = _numText(debt)),
                        ),
                        ActionChip(
                          label: const Text('Yarmi', style: TextStyle(fontSize: 12)),
                          onPressed: () => setS(() => amountCtrl.text = _numText(debt / 2)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text('To‘lov turi:',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: context.subtextColor)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final opt in const ['cash', 'bank', 'card'])
                          ChoiceChip(
                            avatar: Icon(_methodIcon(opt), size: 16),
                            label: Text(_methodLabel(opt), style: const TextStyle(fontSize: 12)),
                            selected: method == opt,
                            onSelected: (_) => setS(() => method = opt),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (amount > 0)
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: (left > 0.009 ? _debtRed : _paidGreen).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          left > 0.009 ? 'To‘lovdan keyin qolgan qarz: ${money(left)}' : 'Qarz to‘liq yopiladi',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                            color: left > 0.009 ? _debtRed : _paidGreen,
                          ),
                        ),
                      ),
                    if (errorText != null) ...[
                      const SizedBox(height: 10),
                      Text(errorText!, style: const TextStyle(color: Colors.red, fontSize: 12.5)),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx, false),
                child: const Text('Bekor qilish'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: _paidGreen, foregroundColor: Colors.white),
                onPressed: busy
                    ? null
                    : () async {
                        final value = parseInput(amountCtrl.text);
                        if (value == null || value <= 0) {
                          setS(() => errorText = 'To‘lov summasini kiriting');
                          return;
                        }
                        if (value > debt + 0.01) {
                          setS(() => errorText = 'To‘lov qarzdan (${money(debt)}) katta bo‘lmasligi kerak');
                          return;
                        }
                        setS(() => busy = true);
                        try {
                          await _stockRepo.payPurchaseDebt(m.id, amount: value > debt ? debt : value, method: method);
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (e) {
                          setS(() {
                            busy = false;
                            errorText = e.toString();
                          });
                        }
                      },
                child: busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('To‘lash', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true && mounted) {
      showMessage(context, 'To‘lov saqlandi');
      _loadData();
    }
  }

  /// Xaridni tahrirlash: miqdor, narx, yetkazib beruvchi, to'lov, muddat va izoh
  Future<void> _openEditDialog(StockMovementRecord m, Product? prod) async {
    final unit = prod?.unit ?? 'birlik';
    final pName = m.productName ?? prod?.name ?? 'Mahsulot #${m.productId}';
    final qtyCtrl = TextEditingController(text: _numText(m.qtyDelta.abs()));
    final costCtrl = TextEditingController(text: _numText(m.unitCost ?? prod?.costPrice ?? 0));
    final supplierCtrl = TextEditingController(text: m.supplier ?? '');
    final paidCtrl = TextEditingController(text: _numText(m.paidAmount ?? 0));
    final noteCtrl = TextEditingController(text: _cleanLegacyNote(m.note));
    String method = m.paymentMethod ?? 'cash';
    DateTime? dueDate = m.dueDate;
    String? errorText;
    bool busy = false;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final q = parseInput(qtyCtrl.text) ?? 0;
          final c = parseInput(costCtrl.text) ?? 0;
          final total = q * c;
          final paid = parseInput(paidCtrl.text) ?? 0;
          final left = total - paid;
          return AlertDialog(
            backgroundColor: context.dialogBg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            title: const Row(
              children: [
                Icon(Icons.edit_rounded, color: AppColors.neonLime),
                SizedBox(width: 10),
                Text('Xaridni tahrirlash', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.greenSoft.withValues(alpha: context.isDark ? 0.12 : 0.6),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.inventory_2_rounded, color: AppColors.green, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(pName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: qtyCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(labelText: 'Miqdor ($unit)'),
                            onChanged: (_) => setS(() {}),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: costCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(labelText: '1 $unit tannarxi', suffixText: 'so‘m'),
                            onChanged: (_) => setS(() {}),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _sumRow('Jami xarid summasi', total),
                    const SizedBox(height: 10),
                    TextField(
                      controller: supplierCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Yetkazib beruvchi (Ta‘minotchi)',
                        prefixIcon: Icon(Icons.business_rounded, size: 20),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text('To‘lov turi:',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: context.subtextColor)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final opt in const ['cash', 'debt', 'bank', 'card'])
                          ChoiceChip(
                            avatar: Icon(_methodIcon(opt), size: 16, color: opt == 'debt' ? _debtRed : null),
                            label: Text(_methodLabel(opt), style: const TextStyle(fontSize: 12)),
                            selected: method == opt,
                            onSelected: (_) => setS(() => method = opt),
                          ),
                      ],
                    ),
                    if (method == 'debt') ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: paidCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'To‘langan summa', suffixText: 'so‘m'),
                              onChanged: (_) => setS(() {}),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                              onPressed: () async {
                                final now = DateTime.now();
                                final picked = await showDatePicker(
                                  context: ctx,
                                  initialDate: dueDate ?? now.add(const Duration(days: 30)),
                                  firstDate: DateTime(2020),
                                  lastDate: DateTime(now.year + 5),
                                );
                                if (picked != null) setS(() => dueDate = picked);
                              },
                              icon: const Icon(Icons.event_rounded, size: 18),
                              label: Text(
                                dueDate != null ? formatDate(dueDate!) : 'Qaytarish muddati',
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      _sumRow('Qolgan qarz', left > 0 ? left : 0, color: left > 0.009 ? _debtRed : _paidGreen),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Hujjat raqami / Izoh',
                        prefixIcon: Icon(Icons.note_alt_rounded, size: 20),
                      ),
                    ),
                    if (errorText != null) ...[
                      const SizedBox(height: 10),
                      Text(errorText!, style: const TextStyle(color: Colors.red, fontSize: 12.5)),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx, false),
                child: const Text('Bekor qilish'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: AppColors.neonLime, foregroundColor: AppColors.ink),
                onPressed: busy
                    ? null
                    : () async {
                        if (q <= 0) {
                          setS(() => errorText = 'Miqdorni to‘g‘ri kiriting');
                          return;
                        }
                        if (parseInput(costCtrl.text) == null || c < 0) {
                          setS(() => errorText = 'Tannarxni to‘g‘ri kiriting');
                          return;
                        }
                        if (method == 'debt' && (paid < 0 || paid > total + 0.01)) {
                          setS(() => errorText = 'To‘langan summa xarid summasidan katta bo‘lmasligi kerak');
                          return;
                        }
                        setS(() => busy = true);
                        try {
                          await _stockRepo.updatePurchase(
                            m.id,
                            quantity: q,
                            unitCost: c,
                            supplier: supplierCtrl.text.trim().isEmpty ? null : supplierCtrl.text.trim(),
                            paymentMethod: method,
                            paidAmount: method == 'debt' ? (paid > total ? total : paid) : null,
                            dueDate: method == 'debt' ? dueDate : null,
                            note: noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
                          );
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (e) {
                          setS(() {
                            busy = false;
                            errorText = e.toString();
                          });
                        }
                      },
                child: busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Saqlash', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true && mounted) {
      showMessage(context, 'Xarid yangilandi');
      _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: FutureBuilder<List<dynamic>>(
        future: Future.wait([_movementsFuture, _productsFuture]),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Xatolik: ${snapshot.error}', style: const TextStyle(color: Colors.red)),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _loadData,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Qayta yuklash'),
                  ),
                ],
              ),
            );
          }

          final movements = snapshot.data![0] as List<StockMovementRecord>;
          final products = snapshot.data![1] as List<Product>;
          final prodMap = {for (final p in products) p.id: p};

          // Filter faqat xaridlar (purchase)
          final purchases = movements.where((m) => m.kind == 'purchase').toList();
          final query = _searchCtrl.text.trim().toLowerCase();

          final filtered = purchases.where((p) {
            if (!_matchesDate(p.createdAt)) return false;
            if (_dateFilter == 'Nasiyalar' && !_isOpenDebt(p)) return false;
            if (_dateFilter == _paidFilter && !_isPaidDebt(p)) return false;
            if (query.isNotEmpty) {
              final prod = prodMap[p.productId];
              final pName = p.productName ?? prod?.name ?? '';
              final note = p.note ?? '';
              final user = p.createdByName ?? '';
              if (!pName.toLowerCase().contains(query) &&
                  !note.toLowerCase().contains(query) &&
                  !(p.supplier ?? '').toLowerCase().contains(query) &&
                  !user.toLowerCase().contains(query)) {
                return false;
              }
            }
            return true;
          }).toList();

          // Statistika
          double totalSpent = 0;
          double totalDebt = 0;
          int debtCount = 0;
          for (final p in filtered) {
            final prod = prodMap[p.productId];
            final cost = p.unitCost ?? prod?.costPrice ?? 0;
            final lineTotal = p.totalCost ?? p.qtyDelta.abs() * cost;
            totalSpent += lineTotal;
            if (_isOpenDebt(p)) {
              totalDebt += p.debt ?? lineTotal;
              debtCount++;
            }
          }

          return RefreshIndicator(
            onRefresh: () async => _loadData(),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                // Top header
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Xaridlar & Ta‘minot',
                          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Xomashyo va tovarlar xaridi, yetkazib beruvchilar va tannarx hisoboti',
                          style: TextStyle(color: context.subtextColor, fontSize: 13),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (purchases.isNotEmpty) ...[
                          OutlinedButton.icon(
                            onPressed: () => _confirmClearAllPurchases(purchases.length),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.redAccent,
                              side: BorderSide(color: Colors.redAccent.withValues(alpha: 0.5)),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                            icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                            label: const Text('Tozalash', style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Builder(
                          builder: (context) {
                            Role? currentRole;
                            try {
                              currentRole = Provider.of<AuthController?>(context, listen: true)?.user?.role;
                            } catch (_) {}
                            if (currentRole == Role.boshliq) return const SizedBox.shrink();
                            return FilledButton.icon(
                              onPressed: () => _openNewPurchaseDialog(products),
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.neonLime,
                                foregroundColor: AppColors.ink,
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              icon: const Icon(Icons.add_shopping_cart_rounded, size: 18),
                              label: const Text('Yangi Xarid Kirimi', style: TextStyle(fontWeight: FontWeight.w800)),
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // KPI Stat Cards
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isSmall = constraints.maxWidth < 440;
                    final cardWidth = isSmall
                        ? (constraints.maxWidth < 360 ? constraints.maxWidth : (constraints.maxWidth - 12) / 2)
                        : (constraints.maxWidth < 950 ? (constraints.maxWidth - 12) / 2 : 220.0);
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        _kpiCard(
                          context,
                          title: 'Jami Xaridlar Summasi',
                          value: money(totalSpent),
                          icon: Icons.account_balance_rounded,
                          color: AppColors.neonLime,
                          width: cardWidth,
                        ),
                        _kpiCard(
                          context,
                          title: debtCount > 0 ? 'Nasiyaga Qarz ($debtCount ta)' : 'Nasiyaga Qarz',
                          value: money(totalDebt),
                          icon: Icons.handshake_rounded,
                          color: const Color(0xFFF59E0B),
                          width: cardWidth,
                        ),
                        _kpiCard(
                          context,
                          title: 'Xarid Operatsiyalari',
                          value: '${filtered.length} ta',
                          icon: Icons.shopping_bag_rounded,
                          color: const Color(0xFF38BDF8),
                          width: cardWidth,
                        ),
                        _kpiCard(
                          context,
                          title: 'Ombordagi Mahsulotlar',
                          value: '${products.length} xil',
                          icon: Icons.inventory_2_rounded,
                          color: const Color(0xFF10B981),
                          width: cardWidth,
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 18),

                // Search & Filter controls
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: context.cardBg,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: context.borderColor),
                  ),
                  child: Column(
                    children: [
                      TextField(
                        controller: _searchCtrl,
                        decoration: InputDecoration(
                          hintText: 'Mahsulot nomi, yetkazib beruvchi, izoh yoki xodim...',
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: _searchCtrl.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() {});
                                  },
                                )
                              : null,
                          isDense: true,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final d in ['Barchasi', 'Bugun', 'Shu hafta', 'Shu oy', 'Nasiyalar', _paidFilter])
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  avatar: d == _paidFilter
                                      ? const Icon(Icons.check_circle_rounded, size: 16, color: Color(0xFF10B981))
                                      : null,
                                  label: Text(d, style: const TextStyle(fontSize: 12)),
                                  selected: _dateFilter == d,
                                  onSelected: (sel) {
                                    if (!sel) return;
                                    setState(() {
                                      _dateFilter = d;
                                      // Tayyor davr tanlansa, kalendar oralig'i bekor qilinadi
                                      if (d == 'Bugun' || d == 'Shu hafta' || d == 'Shu oy' || d == 'Barchasi') {
                                        _customRange = null;
                                      }
                                    });
                                  },
                                ),
                              ),
                            // Ixtiyoriy sana oralig'ini kalendardan tanlash
                            InputChip(
                              avatar: const Icon(Icons.calendar_month_rounded, size: 16),
                              label: Text(
                                _customRange == null
                                    ? 'Sana tanlash'
                                    : (formatDate(_customRange!.start) == formatDate(_customRange!.end)
                                        ? formatDate(_customRange!.start)
                                        : '${formatDate(_customRange!.start)} – ${formatDate(_customRange!.end)}'),
                                style: const TextStyle(fontSize: 12),
                              ),
                              selected: _customRange != null,
                              onPressed: _pickDateRange,
                              onDeleted: _customRange == null ? null : () => setState(() => _customRange = null),
                              deleteIcon: const Icon(Icons.close_rounded, size: 16),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Xaridlar ro'yxati
                if (filtered.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 48),
                    alignment: Alignment.center,
                    child: Column(
                      children: [
                        Icon(Icons.shopping_bag_outlined, size: 52, color: context.subtextColor.withOpacity(0.5)),
                        const SizedBox(height: 12),
                        Text(
                          'Birorta ham xarid yozuvi topilmadi',
                          style: TextStyle(color: context.subtextColor, fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  )
                else
                  for (final item in filtered)
                    _purchaseCard(context, item, prodMap[item.productId]),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _kpiCard(BuildContext context, {
    required String title,
    required String value,
    required IconData icon,
    required Color color,
    double? width,
  }) {
    return Container(
      width: width ?? 220,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderColor),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: color.withOpacity(0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(color: context.subtextColor, fontSize: 11, fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _purchaseCard(BuildContext context, StockMovementRecord m, Product? prod) {
    final pName = m.productName ?? prod?.name ?? 'Mahsulot #${m.productId}';
    final unit = prod?.unit ?? 'birlik';
    final cost = m.unitCost ?? prod?.costPrice ?? 0;
    final totalCost = m.totalCost ?? m.qtyDelta.abs() * cost;
    final openDebt = _isOpenDebt(m);
    final paidDebt = _isPaidDebt(m);
    final paid = m.paidAmount ?? (m.isDebtPurchase ? 0.0 : totalCost);
    final debtLeft = m.debt ?? 0;
    final payColor = openDebt ? _debtRed : _paidGreen;
    final payLabel = openDebt
        ? (paid > 0 ? 'Qarz · qisman to‘langan' : 'Qarz')
        : (paidDebt ? 'Qarz to‘langan' : _methodLabel(m.paymentMethod));
    final note = m.note ?? '';
    final showSupplier = (m.supplier ?? '').isNotEmpty && !note.contains(m.supplier!);
    final overdue = openDebt && m.dueDate != null && m.dueDate!.isBefore(DateTime.now());

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withOpacity(0.15),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.arrow_downward_rounded, color: Color(0xFF10B981), size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        pName,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '+${m.qtyDelta.toStringAsFixed(1)} $unit',
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 15,
                            color: Color(0xFF10B981),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          icon: Icon(Icons.edit_outlined, size: 18, color: context.subtextColor),
                          tooltip: 'Tahrirlash',
                          splashRadius: 18,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                          onPressed: () => _openEditDialog(m, prod),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                          tooltip: 'O‘chirish',
                          splashRadius: 18,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                          onPressed: () => _confirmDeletePurchase(m),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    if (cost > 0) ...[
                      Text(
                        'Tannarx: ${money(cost)} / $unit',
                        style: TextStyle(color: context.subtextColor, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      Text(
                        'Jami: ${money(totalCost)}',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: AppColors.neonLime),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                // To'lov turi va to'langan summa: qarz qizil, qolganlari yashil
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: payColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: payColor.withValues(alpha: 0.45)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(paidDebt ? Icons.check_circle_rounded : _methodIcon(m.paymentMethod),
                              size: 14, color: payColor),
                          const SizedBox(width: 5),
                          Text(payLabel, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: payColor)),
                        ],
                      ),
                    ),
                    Text(
                      'To‘langan: ${money(paid)}',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: _paidGreen),
                    ),
                    if (openDebt)
                      Text(
                        'Qarz: ${money(debtLeft)}',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: _debtRed),
                      ),
                    if (openDebt && m.dueDate != null)
                      Text(
                        '${overdue ? 'Muddati o‘tgan' : 'Muddat'}: ${formatDate(m.dueDate!)}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: overdue ? FontWeight.w800 : FontWeight.w600,
                          color: overdue ? _debtRed : context.subtextColor,
                        ),
                      ),
                  ],
                ),
                if (showSupplier) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.business_rounded, size: 13, color: context.subtextColor),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          'Yetkazib beruvchi: ${m.supplier}',
                          style: TextStyle(fontSize: 12, color: context.subtextColor, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ],
                if (note.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(note, style: TextStyle(color: context.subtextColor, fontSize: 12)),
                  ),
                ],
                if (m.payments.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  for (final pay in m.payments)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '✓ ${formatDateTime(pay.createdAt)} · ${money(pay.amount)} (${_methodLabel(pay.method)})'
                        '${pay.createdByName != null ? ' — ${pay.createdByName}' : ''}',
                        style: const TextStyle(fontSize: 11.5, color: _paidGreen, fontWeight: FontWeight.w600),
                      ),
                    ),
                ],
                if (openDebt) ...[
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: () => _openPayDialog(m, pName),
                    style: FilledButton.styleFrom(
                      backgroundColor: _paidGreen,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      minimumSize: const Size(0, 34),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.payments_rounded, size: 16),
                    label: Text(
                      'To‘lash · qarz ${money(debtLeft)}',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.access_time_rounded, size: 13, color: context.subtextColor),
                        const SizedBox(width: 4),
                        Text(
                          formatDateTime(m.createdAt),
                          style: TextStyle(color: context.subtextColor, fontSize: 11),
                        ),
                      ],
                    ),
                    if (m.createdByName != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.person_rounded, size: 13, color: context.subtextColor),
                          const SizedBox(width: 4),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 180),
                            child: Text(
                              'Qabul qildi: ${m.createdByName}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: context.subtextColor, fontSize: 11),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Mahsulot tanlash uchun qidiruv oynasi (Searchable Picker)
// ---------------------------------------------------------------------------

class _PurchaseProductPickerDialog extends StatefulWidget {
  const _PurchaseProductPickerDialog({
    required this.products,
    required this.current,
  });

  final List<Product> products;
  final Product? current;

  @override
  State<_PurchaseProductPickerDialog> createState() => _PurchaseProductPickerDialogState();
}

class _PurchaseProductPickerDialogState extends State<_PurchaseProductPickerDialog> {
  final _searchCtrl = TextEditingController();
  String _selectedCategory = 'Barchasi';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchCtrl.text.trim().toLowerCase();
    final categories = <String>{'Barchasi'};
    for (final p in widget.products) {
      if (p.category != null && p.category!.trim().isNotEmpty) {
        categories.add(p.category!.trim());
      }
    }

    final filtered = widget.products.where((p) {
      if (_selectedCategory != 'Barchasi' && (p.category ?? '').trim() != _selectedCategory) {
        return false;
      }
      if (query.isNotEmpty) {
        final nameMatch = p.name.toLowerCase().contains(query);
        final skuMatch = p.sku.toLowerCase().contains(query);
        final qrMatch = p.qrCode.toLowerCase().contains(query);
        final catMatch = (p.category ?? '').toLowerCase().contains(query);
        final sortMatch = p.sortLabel.toLowerCase().contains(query);
        return nameMatch || skuMatch || qrMatch || catMatch || sortMatch;
      }
      return true;
    }).toList();

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        width: 520,
        constraints: const BoxConstraints(maxHeight: 600),
        decoration: BoxDecoration(
          color: context.dialogBg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: context.borderColor),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.25),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          children: [
            // Sarlavha
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 12, 12),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: AppColors.greenSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.inventory_2_rounded, color: AppColors.green, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Xarid uchun mahsulotni tanlang',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: context.inkColor,
                          ),
                        ),
                        Text(
                          'Jami: ${widget.products.length} ta mahsulot mavjud',
                          style: TextStyle(fontSize: 11.5, color: context.mutedColor),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () async {
                      final productRepo = context.read<AppRepositories>().products;
                      final prevIds = widget.products.map((e) => e.id).toSet();
                      final saved = await showDialog<bool>(
                        context: context,
                        barrierDismissible: false,
                        builder: (_) => ProductDialog(
                          repo: productRepo,
                          isPurchaseMode: true,
                        ),
                      );
                      if (saved == true && context.mounted) {
                        final fresh = await productRepo.list();
                        if (fresh.isNotEmpty && context.mounted) {
                          final createdProd = fresh.firstWhere(
                            (p) => !prevIds.contains(p.id),
                            orElse: () => fresh.last,
                          );
                          Navigator.pop(context, createdProd);
                        }
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.neonLime,
                      foregroundColor: AppColors.ink,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Yangi mahsulot', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),

            // Qidiruv maydoni
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _searchCtrl,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Mahsulot nomi, kodi yoki artikul bo‘yicha qidirish...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () => setState(() => _searchCtrl.clear()),
                        )
                      : null,
                  filled: true,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: context.borderColor),
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),

            // Kategoriya chip-filtrlari
            if (categories.length > 2) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 32,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: categories.map((cat) {
                    final sel = _selectedCategory == cat;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        label: Text(cat, style: TextStyle(fontSize: 11.5, fontWeight: sel ? FontWeight.w800 : FontWeight.w500)),
                        selected: sel,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _selectedCategory = cat),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],

            const SizedBox(height: 10),
            const Divider(height: 1),

            // Mahsulotlar ro'yxati
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.search_off_rounded, size: 40, color: context.mutedColor),
                          const SizedBox(height: 8),
                          Text(
                            'Hech qanday mahsulot topilmadi',
                            style: TextStyle(fontSize: 13, color: context.mutedColor, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      itemCount: filtered.length,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemBuilder: (ctx, idx) {
                        final p = filtered[idx];
                        final isSel = p.id == widget.current?.id;

                        return InkWell(
                          onTap: () => Navigator.pop(context, p),
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: isSel
                                  ? (context.isDark ? const Color(0xFF1B2E24) : const Color(0xFFE8F5E9))
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: isSel ? AppColors.green : Colors.transparent,
                                width: 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: context.isDark ? const Color(0xFF21262D) : const Color(0xFFF1F3F5),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Center(
                                    child: Icon(
                                      Icons.inventory_2_outlined,
                                      size: 18,
                                      color: isSel ? AppColors.green : context.mutedColor,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              p.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w800,
                                                color: isSel ? AppColors.green : context.inkColor,
                                              ),
                                            ),
                                          ),
                                          // Bir xil nomli mahsulotlarni (1-sort, 2-sort) ajratish uchun
                                          if (p.sortLabel.isNotEmpty) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                              decoration: BoxDecoration(
                                                color: context.isDark
                                                    ? const Color(0xFF332512)
                                                    : const Color(0xFFFEF3C7),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                p.sortLabel,
                                                style: const TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: Color(0xFFD97706),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        'SKU: ${p.sku.isNotEmpty ? p.sku : 'Yo‘q'}',
                                        style: TextStyle(fontSize: 11, color: context.mutedColor),
                                      ),
                                      const SizedBox(height: 4),
                                      // Ombor qoldig'i va tannarx
                                      Wrap(
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        spacing: 8,
                                        runSpacing: 3,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                            decoration: BoxDecoration(
                                              color: p.stock > 0
                                                  ? AppColors.greenSoft
                                                  : Colors.orange.withOpacity(0.15),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              'Hozir: ${p.stock.toStringAsFixed(1)} ${p.unit}',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: p.stock > 0 ? AppColors.green : Colors.orange[800],
                                              ),
                                            ),
                                          ),
                                          Text(
                                            'Tannarx: ${money(p.costPrice)}',
                                            style: TextStyle(fontSize: 11, color: context.mutedColor),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                if (isSel)
                                  const Icon(Icons.check_circle_rounded, color: AppColors.green, size: 20),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Xarid oynasidagi bitta mahsulot qatori
class _PurchaseLine {
  _PurchaseLine({
    required this.product,
    required this.enteredQty,
    required this.enteredUnit,
    required this.baseQty,
    required this.unitCost,
  });

  final Product product;
  final double enteredQty; // foydalanuvchi kiritgan miqdor (dona/pachka/asosiy birlik)
  final String enteredUnit;
  final double baseQty; // omborga yoziladigan asosiy birlikdagi miqdor
  final double unitCost; // asosiy birlik tannarxi

  double get total => baseQty * unitCost;
}
