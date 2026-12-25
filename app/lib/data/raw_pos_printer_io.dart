import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

final class _DocInfo1 extends Struct {
  external Pointer<Utf16> pDocName;
  external Pointer<Utf16> pOutputFile;
  external Pointer<Utf16> pDatatype;
}

typedef _OpenPrinterC = Int32 Function(
    Pointer<Utf16>, Pointer<IntPtr>, Pointer<Void>);
typedef _OpenPrinterD = int Function(
    Pointer<Utf16>, Pointer<IntPtr>, Pointer<Void>);
typedef _StartDocC = Uint32 Function(IntPtr, Uint32, Pointer<_DocInfo1>);
typedef _StartDocD = int Function(int, int, Pointer<_DocInfo1>);
typedef _HandleC = Int32 Function(IntPtr);
typedef _HandleD = int Function(int);
typedef _WriteC = Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>);
typedef _WriteD = int Function(int, Pointer<Uint8>, int, Pointer<Uint32>);

class RawPosPrinter {
  static bool get isSupported => Platform.isWindows;

  /// RGBA rasmni oq-qora qilib, ESC/POS "GS v 0" buyrug'i bilan printerga
  /// RAW holda yuboradi (Windows drayveri chekka hech narsa qilmaydi).
  ///
  /// [headDots] — printer kallagi kengligi nuqtalarda (80 mm: 576, 58 mm: 384).
  /// Rasm undan keng bo'lsa, o'rtasi kesib olinadi; tor bo'lsa, o'rtaga qo'yiladi.
  static Future<void> printRaster({
    required String printerName,
    required Uint8List rgba,
    required int width,
    required int height,
    required int headDots,
    String docName = 'Chek',
  }) async {
    final data = _encode(rgba, width, height, headDots);
    _send(printerName, docName, data);
  }

  static Uint8List _encode(Uint8List rgba, int w, int h, int headDots) {
    final bytesPerRow = (headDots + 7) ~/ 8;
    final xOffset = (w - headDots) ~/ 2; // >0: kesish, <0: chetdan bo'sh joy

    // Chekning pastidagi bo'sh oq qatorlarni tashlab yuboramiz
    var lastRow = h - 1;
    bool rowHasInk(int y) {
      for (var x = 0; x < w; x++) {
        if (_isBlack(rgba, (y * w + x) * 4)) return true;
      }
      return false;
    }

    while (lastRow > 0 && !rowHasInk(lastRow)) {
      lastRow--;
    }
    final rows = lastRow + 1;

    final out = BytesBuilder();
    out.add([0x1B, 0x40]); // ESC @  - printerni boshlang'ich holatga qaytarish
    out.add([0x1C, 0x2E]); // FS .   - xitoycha (Kanji) rejimni o'chirish
    out.add([0x1B, 0x61, 0x00]); // ESC a 0 - chapdan

    const band = 128; // bir buyruqdagi qatorlar soni
    for (var y0 = 0; y0 < rows; y0 += band) {
      final bandRows = (y0 + band > rows) ? rows - y0 : band;
      out.add([
        0x1D, 0x76, 0x30, 0x00, // GS v 0, oddiy o'lcham
        bytesPerRow & 0xFF, (bytesPerRow >> 8) & 0xFF,
        bandRows & 0xFF, (bandRows >> 8) & 0xFF,
      ]);
      final buf = Uint8List(bytesPerRow * bandRows);
      for (var y = 0; y < bandRows; y++) {
        final sy = y0 + y;
        for (var dx = 0; dx < headDots; dx++) {
          final sx = dx + xOffset;
          if (sx < 0 || sx >= w) continue;
          if (_isBlack(rgba, (sy * w + sx) * 4)) {
            buf[y * bytesPerRow + (dx >> 3)] |= 0x80 >> (dx & 7);
          }
        }
      }
      out.add(buf);
    }

    out.add([0x1B, 0x64, 0x04]); // ESC d 4 - 4 qator surish
    out.add([0x1D, 0x56, 0x42, 0x00]); // GS V B 0 - qog'ozni kesish
    return out.toBytes();
  }

  static bool _isBlack(Uint8List px, int i) {
    if (px[i + 3] < 128) return false; // shaffof = oq
    final lum = (px[i] * 299 + px[i + 1] * 587 + px[i + 2] * 114) ~/ 1000;
    return lum < 160;
  }

  static void _send(String printerName, String docName, Uint8List data) {
    final lib = DynamicLibrary.open('winspool.drv');
    final openPrinter =
        lib.lookupFunction<_OpenPrinterC, _OpenPrinterD>('OpenPrinterW');
    final startDoc =
        lib.lookupFunction<_StartDocC, _StartDocD>('StartDocPrinterW');
    final startPage =
        lib.lookupFunction<_HandleC, _HandleD>('StartPagePrinter');
    final writePrinter =
        lib.lookupFunction<_WriteC, _WriteD>('WritePrinter');
    final endPage = lib.lookupFunction<_HandleC, _HandleD>('EndPagePrinter');
    final endDoc = lib.lookupFunction<_HandleC, _HandleD>('EndDocPrinter');
    final closePrinter =
        lib.lookupFunction<_HandleC, _HandleD>('ClosePrinter');

    final pName = printerName.toNativeUtf16();
    final pDoc = docName.toNativeUtf16();
    final pType = 'RAW'.toNativeUtf16();
    final pHandle = calloc<IntPtr>();
    final docInfo = calloc<_DocInfo1>();
    final pData = calloc<Uint8>(data.length);
    final pWritten = calloc<Uint32>();
    try {
      if (openPrinter(pName, pHandle, nullptr) == 0) {
        throw Exception('"$printerName" printeri topilmadi yoki ochilmadi');
      }
      final h = pHandle.value;
      try {
        docInfo.ref
          ..pDocName = pDoc
          ..pOutputFile = nullptr
          ..pDatatype = pType;
        if (startDoc(h, 1, docInfo) == 0) {
          throw Exception('Printerda chop etish boshlanmadi');
        }
        startPage(h);
        pData.asTypedList(data.length).setAll(0, data);
        final ok = writePrinter(h, pData, data.length, pWritten);
        endPage(h);
        endDoc(h);
        if (ok == 0 || pWritten.value != data.length) {
          throw Exception('Printerga ma\'lumot to\'liq yuborilmadi');
        }
      } finally {
        closePrinter(h);
      }
    } finally {
      calloc.free(pName);
      calloc.free(pDoc);
      calloc.free(pType);
      calloc.free(pHandle);
      calloc.free(docInfo);
      calloc.free(pData);
      calloc.free(pWritten);
    }
  }
}
