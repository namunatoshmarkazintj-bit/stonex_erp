import 'dart:typed_data';

class RawPosPrinter {
  static bool get isSupported => false;

  static Future<void> printRaster({
    required String printerName,
    required Uint8List rgba,
    required int width,
    required int height,
    required int headDots,
    String docName = 'Chek',
  }) async {
    throw UnsupportedError('Drayversiz chop etish faqat Windows\'da ishlaydi');
  }
}
