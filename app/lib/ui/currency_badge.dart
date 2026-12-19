import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../state/currency_controller.dart';
import 'common.dart';

/// Topbarda va mobil ekranda ko'rinadigan valyuta kursi vidjeti.
class CurrencyBadge extends StatelessWidget {
  const CurrencyBadge({super.key, this.isCompact = false});

  final bool isCompact;

  @override
  Widget build(BuildContext context) {
    final currency = context.watch<CurrencyController>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final badge = InkWell(
      onTap: () => showCurrencyDialog(context),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding:
            EdgeInsets.symmetric(horizontal: isCompact ? 8 : 12, vertical: 6),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E2530) : const Color(0xFFF0FDF4),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: currency.isCustom
                ? const Color(0xFFF59E0B).withValues(alpha: 0.5)
                : const Color(0xFF10B981).withValues(alpha: 0.35),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 4,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (currency.isLoading)
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Color(0xFF10B981)),
              )
            else
              Text(
                isCompact
                    ? '\$1 = ${money(currency.usdRate).replaceAll(" so‘m", "")}'
                    : '\$1 = ${money(currency.usdRate)}',
                style: TextStyle(
                  fontSize: isCompact ? 11.5 : 12.5,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF065F46),
                ),
              ),
            if (currency.isCustom && !isCompact) ...[
              const SizedBox(width: 4),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'Do‘kon',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFD97706),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
    if (!currency.isCustom) return badge;
    // Qo'lda kurs qo'yilgan: yonida "Qaytarish" — real vaqtdagi kursga qaytadi
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        badge,
        const SizedBox(width: 4),
        Tooltip(
          message: 'Qaytarish: Markaziy bankning hozirgi kursi',
          child: InkWell(
            onTap: currency.isLoading
                ? null
                : () async {
                    await currency.resetToLiveRate();
                    if (context.mounted) {
                      showMessage(context, 'Real kurs: \$1 = ${money(currency.usdRate)}');
                    }
                  },
            borderRadius: BorderRadius.circular(20),
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.restart_alt_rounded, size: 16, color: Color(0xFFD97706)),
            ),
          ),
        ),
      ],
    );
  }
}

/// Kursni ko'rish, Markaziy Bankdan yangilash yoki o'zgartirish dialogi
Future<void> showCurrencyDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => const _CurrencySettingsDialog(),
  );
}

class _CurrencySettingsDialog extends StatefulWidget {
  const _CurrencySettingsDialog();

  @override
  State<_CurrencySettingsDialog> createState() =>
      _CurrencySettingsDialogState();
}

class _CurrencySettingsDialogState extends State<_CurrencySettingsDialog> {
  late final TextEditingController _customRateCtrl;
  bool _useCustom = false;
  final double _calcUsd = 100;
  final double _calcUzs = 1000000;

  @override
  void initState() {
    super.initState();
    final currency = context.read<CurrencyController>();
    _useCustom = currency.isCustom;
    _customRateCtrl =
        TextEditingController(text: currency.usdRate.round().toString());
  }

  @override
  void dispose() {
    _customRateCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currency = context.watch<CurrencyController>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AlertDialog(
      backgroundColor: context.cardColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.currency_exchange_rounded,
                color: Color(0xFF10B981), size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Valyuta kursi (USD / UZS)',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                Text(
                  'Markaziy Bank kursi va do‘kon narxlari',
                  style: TextStyle(fontSize: 12, color: context.mutedColor),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 20),
            onPressed: () => Navigator.pop(context),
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
              // 1. Markaziy Bank (CBU) Rasmiy Kursi Kartochkasi
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1C222B)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF2C3340)
                        : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '🇺🇿 O‘zbekiston MB (CBU)',
                            style: TextStyle(
                                fontSize: 12.5, fontWeight: FontWeight.w700),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (currency.isLoading)
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Color(0xFF10B981)),
                          )
                        else
                          InkWell(
                            onTap: () => currency.fetchLiveRate(),
                            borderRadius: BorderRadius.circular(8),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              child: Row(
                                children: [
                                  Icon(Icons.refresh_rounded,
                                      size: 14, color: Color(0xFF10B981)),
                                  SizedBox(width: 4),
                                  Text(
                                    'Yangilash',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF10B981),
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
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text.rich(
                          TextSpan(
                            children: [
                              const TextSpan(
                                text: '1 USD = ',
                                style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.muted),
                              ),
                              TextSpan(
                                text: money(currency.cbuRate),
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF10B981),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (currency.cbuDiff.isNotEmpty &&
                            currency.cbuDiff != '0.00')
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: currency.cbuDiff.startsWith('-')
                                  ? const Color(0xFFEF4444)
                                      .withValues(alpha: 0.12)
                                  : const Color(0xFF10B981)
                                      .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              currency.cbuDiff,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: currency.cbuDiff.startsWith('-')
                                    ? const Color(0xFFEF4444)
                                    : const Color(0xFF10B981),
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (currency.cbuDate.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Rasmiy sana: ${currency.cbuDate}',
                        style:
                            TextStyle(fontSize: 11, color: context.mutedColor),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // 2. Hisob-kitobda ishlatiladigan kurs (qo'lda o'zgartirish yoki real kursga qaytarish)
              Text(
                currency.isCustom
                    ? 'Hozir do‘kon kursi ishlatilmoqda: \$1 = ${money(currency.usdRate)}'
                    : 'Hozir Markaziy bank kursi ishlatilmoqda: \$1 = ${money(currency.usdRate)}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: currency.isCustom ? const Color(0xFFD97706) : const Color(0xFF10B981),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _customRateCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'O‘z kursingiz (arzonroq yoki qimmatroq hisoblash uchun)',
                  prefixText: '\$1 = ',
                  suffixText: 'so‘m',
                  filled: true,
                  fillColor: isDark ? const Color(0xFF161B22) : const Color(0xFFF1F5F9),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () {
                        final val = parseInput(_customRateCtrl.text);
                        if (val != null && val > 0) {
                          currency.setCustomRate(val);
                          setState(() => _useCustom = true);
                          showMessage(context, 'Kurs \$1 = ${money(val)} qilib belgilandi');
                        }
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFF59E0B),
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.save_rounded, size: 16),
                      label: const Text('Saqlash'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: currency.isLoading
                          ? null
                          : () async {
                              await currency.resetToLiveRate();
                              if (!mounted) return;
                              setState(() {
                                _useCustom = false;
                                _customRateCtrl.text = currency.usdRate.round().toString();
                              });
                            },
                      icon: const Icon(Icons.restart_alt_rounded, size: 16),
                      label: const Text('Qaytarish (real kurs)'),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 16),

              // 3. Tezkor konvertor kalkulyatori
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF141820)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Tezkor hisob-kitob (Kalkulyator):',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          '\$100 =',
                          style: TextStyle(
                              fontSize: 12,
                              color: AppColors.muted,
                              fontWeight: FontWeight.w600),
                        ),
                        Text(
                          money(currency.toUzs(_calcUsd)),
                          style: const TextStyle(
                              fontSize: 12.5, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          '1 000 000 so‘m =',
                          style: TextStyle(
                              fontSize: 12,
                              color: AppColors.muted,
                              fontWeight: FontWeight.w600),
                        ),
                        Text(
                          moneyUsd(currency.toUsd(_calcUzs)),
                          style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF10B981)),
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
          onPressed: () => Navigator.pop(context),
          child: const Text('Yopish'),
        ),
      ],
    );
  }
}
