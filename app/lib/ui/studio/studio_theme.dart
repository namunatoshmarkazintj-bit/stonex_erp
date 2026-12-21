import 'package:flutter/material.dart';

// ERP'ning ThemeX kengaytmasi ataylab olinmaydi: Studio ichida StudioX ishlaydi
export '../../core/theme.dart' show AppColors;

/// Reklama saytining (namuna-tosh-markazi) ranglari: themes.css bilan bir xil.
class StudioColors {
  static const gold = Color(0xFFD4AF37);
  static const goldDeep = Color(0xFFA67C24);

  /// Poster har doim saytning qora ko'rinishida chiqadi.
  static const night = Color(0xFF080808);
  static const nightCard = Color(0xFF141414);
  static const onGoldDark = Color(0xFF171208);
}

/// Studio ekranlari shu nomlarni ishlatadi; qiymatlar saytniki.
extension StudioX on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  Color _c(int light, int dark) => Color(isDark ? dark : light);

  Color get scaffoldBg => _c(0xFFF8F7F3, 0xFF080808);
  Color get cardColor => _c(0xFFFFFFFF, 0xFF141414);
  Color get cardBg => cardColor;
  Color get inkColor => _c(0xFF171717, 0xFFFFFFFF);
  Color get mutedColor => _c(0xFF64615B, 0xFFA3A3A3);
  Color get subtextColor => mutedColor;
  Color get navColor => _c(0xFF555149, 0xFFB3B0A9);
  Color get borderColor => _c(0x18171717, 0x1FFFFFFF);

  /// Rasm o'rni va kulrang maydonlar foni.
  Color get stageColor => _c(0xFFF0EFEB, 0xFF1B1B1B);

  /// Tilla: chiziq va belgilar uchun / matn uchun.
  Color get gold => _c(0xFFA67C24, 0xFFD4AF37);
  Color get goldInk => _c(0xFF805B17, 0xFFD4AF37);
  Color get goldBorder => _c(0x45A67C24, 0x40D4AF37);
  Color get goldWash => _c(0x14A67C24, 0x14D4AF37);

  Color get buttonStart => _c(0xFF927024, 0xFFE4C461);
  Color get buttonBg => _c(0xFF805C18, 0xFFD4AF37);
  Color get buttonText => _c(0xFFFFFFFF, 0xFF171208);
}

/// Sayt shriftlari; o'rnatilmagan bo'lsa tizim shriftiga o'tadi.
const studioHeadingFont = 'Manrope';
const studioBodyFont = 'DM Sans';
const studioSerifFont = 'Georgia';
const _fallback = ['Segoe UI', 'Roboto', 'sans-serif'];

/// Saytdagi kichik, oralig'i keng yozuv (masalan "MAHSULOTLAR KATALOGI").
TextStyle studioEyebrow(BuildContext context) => TextStyle(
      fontSize: 10.5,
      fontWeight: FontWeight.w600,
      letterSpacing: 2,
      color: context.goldInk,
    );

TextStyle studioHeading(BuildContext context, double size) => TextStyle(
      fontFamily: studioHeadingFont,
      fontFamilyFallback: _fallback,
      fontSize: size,
      height: 1.15,
      fontWeight: FontWeight.w500,
      letterSpacing: -size * 0.03,
      color: context.inkColor,
    );

/// Studio bo'limini saytning ko'rinishiga o'raydi (och va tungi rejim).
/// Dialoglar ham shu mavzuni oladi, ERP'ning qolgan oynalari o'zgarmaydi.
class StudioTheme extends StatelessWidget {
  const StudioTheme({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context;
    final radius = BorderRadius.circular(2);
    final shape = RoundedRectangleBorder(borderRadius: radius);
    final base = Theme.of(context);
    OutlineInputBorder input(Color color, [double w = 1]) => OutlineInputBorder(
        borderRadius: radius, borderSide: BorderSide(color: color, width: w));
    const label = TextStyle(
        fontFamily: studioBodyFont,
        fontFamilyFallback: _fallback,
        fontWeight: FontWeight.w600,
        fontSize: 13);

    final chipText = WidgetStateColor.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.buttonText : c.inkColor);
    final theme = base.copyWith(
      colorScheme: base.colorScheme.copyWith(
        primary: c.gold,
        onPrimary: c.buttonText,
        secondary: c.gold,
        onSecondary: c.buttonText,
        secondaryContainer: c.goldWash,
        onSecondaryContainer: c.goldInk,
        surface: c.cardColor,
        onSurface: c.inkColor,
        onSurfaceVariant: c.mutedColor,
        outline: c.goldBorder,
        outlineVariant: c.borderColor,
        surfaceTint: Colors.transparent,
      ),
      scaffoldBackgroundColor: c.scaffoldBg,
      cardColor: c.cardColor,
      dividerColor: c.borderColor,
      iconTheme: IconThemeData(color: c.navColor),
      textTheme: base.textTheme.apply(
        fontFamily: studioBodyFont,
        fontFamilyFallback: _fallback,
        bodyColor: c.inkColor,
        displayColor: c.inkColor,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.cardColor,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
            borderRadius: radius, side: BorderSide(color: c.goldBorder)),
        titleTextStyle: studioHeading(c, 20),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.cardColor,
        labelStyle: TextStyle(color: c.mutedColor),
        hintStyle: TextStyle(color: c.mutedColor),
        floatingLabelStyle: TextStyle(color: c.goldInk),
        prefixIconColor: c.mutedColor,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: input(c.borderColor),
        enabledBorder: input(c.borderColor),
        focusedBorder: input(c.gold, 1.4),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.buttonBg,
          foregroundColor: c.buttonText,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: shape,
          textStyle: label,
        ).copyWith(
          // Saytdagi tugma: chapdan o'ngga yengil tilla gradient
          backgroundBuilder: (context, states, child) {
            final plain = states.contains(WidgetState.disabled) ||
                states.contains(WidgetState.hovered);
            return DecoratedBox(
              decoration: plain
                  ? const BoxDecoration()
                  : BoxDecoration(
                      gradient:
                          LinearGradient(colors: [c.buttonStart, c.buttonBg])),
              child: child,
            );
          },
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.inkColor,
          backgroundColor: c.cardColor,
          side: BorderSide(color: c.goldBorder),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: shape,
          textStyle: label,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
            foregroundColor: c.goldInk, shape: shape, textStyle: label),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: c.cardColor,
        selectedColor: c.buttonBg,
        checkmarkColor: c.buttonText,
        side: BorderSide(color: c.goldBorder),
        shape: shape,
        labelStyle: TextStyle(color: chipText),
        secondaryLabelStyle: TextStyle(color: chipText),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: c.gold),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? c.buttonBg : Colors.transparent),
        checkColor: WidgetStatePropertyAll(c.buttonText),
        side: BorderSide(color: c.gold),
      ),
    );

    return Theme(
      data: theme,
      child: DefaultTextStyle.merge(
        style: TextStyle(
          fontFamily: studioBodyFont,
          fontFamilyFallback: _fallback,
          color: c.inkColor,
        ),
        child: child,
      ),
    );
  }
}
