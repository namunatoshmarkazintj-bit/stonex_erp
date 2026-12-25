import 'dart:typed_data';

import '../core/brand.dart';
import 'receipt_logo_data.dart';
import 'receipt_logo_kafel_data.dart';

/// Chekdagi logotip: brendga qarab NTJ yoki Namuna Kafel.
class BrandReceiptLogo {
  static bool get _kafel => Brand.id == 'kafel';
  static String get base64PngWhite =>
      _kafel ? ReceiptLogoDataKafel.base64PngWhite : ReceiptLogoData.base64PngWhite;
  static Uint8List get bytes =>
      _kafel ? ReceiptLogoDataKafel.bytes : ReceiptLogoData.bytes;
  static Uint8List get bytesWhite =>
      _kafel ? ReceiptLogoDataKafel.bytesWhite : ReceiptLogoData.bytesWhite;
  static String get alt => Brand.appTitle;
}
