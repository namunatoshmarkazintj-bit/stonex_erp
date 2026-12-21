import 'package:flutter/material.dart';

import '../core/theme.dart';

/// Kirish va PIN oynalari ranglari. Reklama ilovasi (`--studio`) mijozlar sayti
/// uslubida (qora-oltin, o‘tkir burchak), asosiy ERP esa o‘z ranglarida qoladi.
abstract final class AuthPalette {
  static bool studio = false;

  static Color _pick(int studioColor, int erpColor) =>
      Color(studio ? studioColor : erpColor);

  static Color get accent =>
      studio ? const Color(0xFFD4AF37) : AppColors.neonLime;
  static Color get glow => _pick(0xFFA67C24, 0xFF0284C7);
  static Color get background => _pick(0xFF080808, 0xFF070A0F);
  static Color get panel => _pick(0xFF141414, 0xFF0D121B);
  static Color get field => _pick(0xFF1C1B18, 0xFF141B26);
  static Color get key => _pick(0xFF1A1917, 0xFF131B27);
  static Color get dialog => _pick(0xFF141414, 0xFF161F2E);
  static Color get muted => _pick(0xFFA9A59B, 0xFF94A3B8);
  static Color get hint => _pick(0xFF8A867C, 0xFF64748B);
  static Color get label => _pick(0xFFDAD6CB, 0xFFCBD5E1);
  static Color get gridLine => _pick(0xFF1A1814, 0xFF131924);
  static Color get gridDot => _pick(0xFF2B261A, 0xFF1E2838);

  static BorderRadius radius(double erp) =>
      BorderRadius.circular(studio ? 2 : erp);
}
