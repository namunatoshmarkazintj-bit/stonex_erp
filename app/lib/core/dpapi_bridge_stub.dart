import 'dart:typed_data';

class DpapiBridge {
  static bool get isSupported => false;

  static Uint8List? protect(Uint8List plain) => null;

  static Uint8List? unprotect(Uint8List protectedBlob) => null;

  static String? readKeyFile(String folderName) => null;

  static void writeKeyFile(String folderName, String content) {}
}
