import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

final class _DataBlob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

typedef _CryptProtectC = Int32 Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Void> szDataDescr,
  Pointer<Void> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  Uint32 dwFlags,
  Pointer<_DataBlob> pDataOut,
);
typedef _CryptProtectD = int Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Void> szDataDescr,
  Pointer<Void> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  int dwFlags,
  Pointer<_DataBlob> pDataOut,
);

typedef _LocalFreeC = Pointer<Void> Function(Pointer<Void> hMem);
typedef _LocalFreeD = Pointer<Void> Function(Pointer<Void> hMem);

/// Windows DPAPI (CryptProtectData / CryptUnprotectData) ko'prik klassi.
/// Lokal shifrlash kalitini joriy Windows foydalanuvchisi va qurilmasiga bog'laydi.
class DpapiBridge {
  static const int _cryptprotectUiForbidden = 0x1;

  static DynamicLibrary? _crypt32;
  static DynamicLibrary? _kernel32;
  static bool _initAttempted = false;

  static bool get isSupported => Platform.isWindows;

  static void _ensureLibs() {
    if (_initAttempted || !Platform.isWindows) return;
    _initAttempted = true;
    try {
      _crypt32 = DynamicLibrary.open('crypt32.dll');
      _kernel32 = DynamicLibrary.open('kernel32.dll');
    } catch (_) {
      _crypt32 = null;
      _kernel32 = null;
    }
  }

  static Uint8List? protect(Uint8List plain) => _transform('CryptProtectData', plain);

  static Uint8List? unprotect(Uint8List protectedBlob) =>
      _transform('CryptUnprotectData', protectedBlob);

  static Uint8List? _transform(String fnName, Uint8List input) {
    if (!Platform.isWindows || input.isEmpty) return null;
    _ensureLibs();
    final c32 = _crypt32;
    final k32 = _kernel32;
    if (c32 == null || k32 == null) return null;

    final fn = c32.lookupFunction<_CryptProtectC, _CryptProtectD>(fnName);
    final localFree = k32.lookupFunction<_LocalFreeC, _LocalFreeD>('LocalFree');

    final inBuf = calloc<Uint8>(input.length);
    final blobIn = calloc<_DataBlob>();
    final blobOut = calloc<_DataBlob>();
    try {
      inBuf.asTypedList(input.length).setAll(0, input);
      blobIn.ref.cbData = input.length;
      blobIn.ref.pbData = inBuf;
      blobOut.ref.cbData = 0;
      blobOut.ref.pbData = nullptr;

      final ok = fn(
        blobIn,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
        _cryptprotectUiForbidden,
        blobOut,
      );
      if (ok == 0 || blobOut.ref.pbData == nullptr || blobOut.ref.cbData <= 0) {
        return null;
      }
      final copy = Uint8List.fromList(
        blobOut.ref.pbData.asTypedList(blobOut.ref.cbData),
      );
      return copy;
    } catch (_) {
      return null;
    } finally {
      if (blobOut.ref.pbData != nullptr) {
        localFree(blobOut.ref.pbData.cast<Void>());
      }
      calloc.free(inBuf);
      calloc.free(blobIn);
      calloc.free(blobOut);
    }
  }

  static File? _keyFile(String folderName) {
    if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) return null;
    try {
      final base = Platform.environment['APPDATA'] ??
          Platform.environment['HOME'] ??
          Directory.systemTemp.path;
      final dir = Directory('$base/$folderName');
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      return File('${dir.path}/.device_mk.bin');
    } catch (_) {
      return null;
    }
  }

  static String? readKeyFile(String folderName) {
    try {
      final f = _keyFile(folderName);
      if (f != null && f.existsSync()) {
        final s = f.readAsStringSync().trim();
        return s.isEmpty ? null : s;
      }
    } catch (_) {}
    return null;
  }

  static void writeKeyFile(String folderName, String content) {
    try {
      final f = _keyFile(folderName);
      if (f != null) {
        f.writeAsStringSync(content);
      }
    } catch (_) {}
  }
}
