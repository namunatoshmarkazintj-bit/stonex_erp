import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../data/local_storage_service.dart';
import 'brand.dart';
import 'dpapi_bridge_stub.dart' if (dart.library.ffi) 'dpapi_bridge_io.dart';

/// Lokal PIN kodlarni xavfsiz (salt + ko'p bosqichli SHA-256) xeshlash va
/// sessiya/kesh ma'lumotlarini Encrypt-then-MAC (SHA-256-CTR + HMAC-SHA256 + Windows DPAPI)
/// orqali shifrlash. Tashqi kripto paketlarsiz sof Dart implementatsiyasi.
class LocalCrypto {
  static const int _pinRounds = 5000;
  static const String _encPrefix = 'enc\$v1\$';
  static const String _masterPrefKey = Brand.deviceKeyPref;
  static Uint8List? _cachedMasterKey;

  static void resetMasterKeyForTest() {
    _cachedMasterKey = null;
  }

  static bool isSealed(String text) => text.trimLeft().startsWith(_encPrefix);

  static Uint8List _getOrCreateMasterKey() {
    if (_cachedMasterKey != null) return _cachedMasterKey!;

    String? encoded = LocalStorageService.getString(_masterPrefKey);
    if (encoded == null || encoded.trim().isEmpty) {
      encoded = DpapiBridge.readKeyFile(Brand.storageFolder);
      if (encoded != null && encoded.isNotEmpty) {
        LocalStorageService.setString(_masterPrefKey, encoded);
      }
    }

    if (encoded != null && encoded.isNotEmpty) {
      final decoded = _decodeStoredMasterKey(encoded);
      if (decoded != null && decoded.length == 32) {
        _cachedMasterKey = decoded;
        return decoded;
      }
    }

    final rng = Random.secure();
    final fresh = Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
    String toStore;
    final dpapiProtected = DpapiBridge.protect(fresh);
    if (dpapiProtected != null) {
      toStore = 'dpapi\$${base64UrlEncode(dpapiProtected)}';
    } else {
      toStore = 'raw\$${base64UrlEncode(fresh)}';
    }
    LocalStorageService.setString(_masterPrefKey, toStore);
    DpapiBridge.writeKeyFile(Brand.storageFolder, toStore);
    _cachedMasterKey = fresh;
    return fresh;
  }

  static Uint8List? _decodeStoredMasterKey(String encoded) {
    try {
      final trimmed = encoded.trim();
      if (trimmed.startsWith('dpapi\$')) {
        final blob = base64Url.decode(trimmed.substring('dpapi\$'.length));
        return DpapiBridge.unprotect(Uint8List.fromList(blob));
      }
      if (trimmed.startsWith('raw\$')) {
        return Uint8List.fromList(base64Url.decode(trimmed.substring('raw\$'.length)));
      }
    } catch (_) {}
    return null;
  }

  static Uint8List hmacSha256(List<int> key, List<int> data) {
    const blockSize = 64;
    var k = key.length > blockSize ? sha256Bytes(key) : Uint8List.fromList(key);
    final paddedKey = Uint8List(blockSize)..setAll(0, k);
    final iPad = Uint8List(blockSize);
    final oPad = Uint8List(blockSize);
    for (var i = 0; i < blockSize; i++) {
      iPad[i] = paddedKey[i] ^ 0x36;
      oPad[i] = paddedKey[i] ^ 0x5c;
    }
    final inner = sha256Bytes([...iPad, ...data]);
    return sha256Bytes([...oPad, ...inner]);
  }

  static Uint8List _ctrCrypt(Uint8List encKey, List<int> nonce, List<int> input) {
    final out = Uint8List(input.length);
    var offset = 0;
    var counter = 0;
    while (offset < input.length) {
      final block = sha256Bytes([
        ...encKey,
        ...nonce,
        (counter >> 24) & 0xff,
        (counter >> 16) & 0xff,
        (counter >> 8) & 0xff,
        counter & 0xff,
      ]);
      final take = (input.length - offset < block.length) ? input.length - offset : block.length;
      for (var i = 0; i < take; i++) {
        out[offset + i] = input[offset + i] ^ block[i];
      }
      offset += take;
      counter++;
    }
    return out;
  }

  /// Matnni autentifikatsiya qilingan shifrga aylantiradi (`enc$v1$...`).
  static String sealText(String plaintext, {List<int>? customMasterKey}) {
    final master = customMasterKey != null
        ? sha256Bytes(customMasterKey)
        : _getOrCreateMasterKey();
    final encKey = sha256Bytes([...master, ...utf8.encode('enc-v1')]);
    final macKey = sha256Bytes([...master, ...utf8.encode('mac-v1')]);

    final rng = Random.secure();
    final nonce = Uint8List.fromList(List<int>.generate(16, (_) => rng.nextInt(256)));
    final plainBytes = utf8.encode(plaintext);
    final cipher = _ctrCrypt(encKey, nonce, plainBytes);
    final tag = hmacSha256(macKey, [...nonce, ...cipher]);
    return '$_encPrefix${base64UrlEncode(nonce)}\$${base64UrlEncode(cipher)}\$${base64UrlEncode(tag)}';
  }

  /// Shifrlangan matnni imzoni tekshirgan holda ochadi.
  /// Agar eski versiyadan qolgan ochiq JSON bo'lsa, moslik uchun uni qaytaradi.
  /// Agar imzo buzilgan (o'zgartirilgan) bo'lsa, `null` qaytaradi.
  static String? unsealText(String stored, {List<int>? customMasterKey}) {
    final trimmed = stored.trim();
    if (trimmed.isEmpty) return null;
    if (!trimmed.startsWith(_encPrefix)) {
      return stored;
    }
    final parts = trimmed.split('\$');
    if (parts.length != 5) return null;
    try {
      final nonce = base64Url.decode(parts[2]);
      final cipher = base64Url.decode(parts[3]);
      final actualTag = base64Url.decode(parts[4]);
      if (nonce.length != 16 || actualTag.length != 32) return null;

      final master = customMasterKey != null
          ? sha256Bytes(customMasterKey)
          : _getOrCreateMasterKey();
      final encKey = sha256Bytes([...master, ...utf8.encode('enc-v1')]);
      final macKey = sha256Bytes([...master, ...utf8.encode('mac-v1')]);

      final expectedTag = hmacSha256(macKey, [...nonce, ...cipher]);
      if (!constantTimeEquals(expectedTag, actualTag)) {
        return null;
      }
      final plainBytes = _ctrCrypt(encKey, nonce, cipher);
      return utf8.decode(plainBytes);
    } catch (_) {
      return null;
    }
  }

  static String hashPin(String pin) {
    final rng = Random.secure();
    final salt = List<int>.generate(16, (_) => rng.nextInt(256));
    final digest = _derive(utf8.encode(pin), salt, _pinRounds);
    return 's256\$${base64UrlEncode(salt)}\$${base64UrlEncode(digest)}';
  }

  static bool verifyPinHash(String pin, String stored) {
    final parts = stored.split('\$');
    if (parts.length != 3 || parts[0] != 's256') return false;
    try {
      final salt = base64Url.decode(parts[1]);
      final expected = base64Url.decode(parts[2]);
      final actual = _derive(utf8.encode(pin), salt, _pinRounds);
      return constantTimeEquals(actual, expected);
    } catch (_) {
      return false;
    }
  }

  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static Uint8List _derive(List<int> secret, List<int> salt, int rounds) {
    var acc = sha256Bytes([...salt, ...secret]);
    for (var i = 1; i < rounds; i++) {
      acc = sha256Bytes([...acc, ...salt]);
    }
    return acc;
  }

  static final List<int> _k = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  static int _rotr(int x, int n) => ((x & 0xffffffff) >>> n) | ((x << (32 - n)) & 0xffffffff);

  static Uint8List sha256Bytes(List<int> input) {
    final bitLen = input.length * 8;
    final padded = <int>[...input, 0x80];
    while ((padded.length % 64) != 56) {
      padded.add(0);
    }
    for (var shift = 56; shift >= 0; shift -= 8) {
      padded.add((bitLen >> shift) & 0xff);
    }

    final h = <int>[
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];

    final w = List<int>.filled(64, 0);
    for (var offset = 0; offset < padded.length; offset += 64) {
      for (var i = 0; i < 16; i++) {
        final j = offset + i * 4;
        w[i] = ((padded[j] & 0xff) << 24) |
            ((padded[j + 1] & 0xff) << 16) |
            ((padded[j + 2] & 0xff) << 8) |
            (padded[j + 3] & 0xff);
      }
      for (var i = 16; i < 64; i++) {
        final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ ((w[i - 15] & 0xffffffff) >>> 3);
        final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ ((w[i - 2] & 0xffffffff) >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }

      var a = h[0], b = h[1], c = h[2], d = h[3];
      var e = h[4], f = h[5], g = h[6], hh = h[7];

      for (var i = 0; i < 64; i++) {
        final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
        final ch = (e & f) ^ ((~e) & g);
        final temp1 = (hh + s1 + ch + _k[i] + w[i]) & 0xffffffff;
        final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xffffffff;

        hh = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
      }

      h[0] = (h[0] + a) & 0xffffffff;
      h[1] = (h[1] + b) & 0xffffffff;
      h[2] = (h[2] + c) & 0xffffffff;
      h[3] = (h[3] + d) & 0xffffffff;
      h[4] = (h[4] + e) & 0xffffffff;
      h[5] = (h[5] + f) & 0xffffffff;
      h[6] = (h[6] + g) & 0xffffffff;
      h[7] = (h[7] + hh) & 0xffffffff;
    }

    final out = Uint8List(32);
    for (var i = 0; i < 8; i++) {
      out[i * 4] = (h[i] >> 24) & 0xff;
      out[i * 4 + 1] = (h[i] >> 16) & 0xff;
      out[i * 4 + 2] = (h[i] >> 8) & 0xff;
      out[i * 4 + 3] = h[i] & 0xff;
    }
    return out;
  }
}
