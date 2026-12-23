import 'dart:collection';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Mahsulot rasmlariga ishlov berish (Reklama Studio katalogi uchun).
///
/// * [splitFrontBack] — bitta rasmda yonma-yon turgan old (chap) va orqa (o'ng) tomonni ikkiga bo'ladi:
///   kesish joyi o'rtadagi eng oq ustun bo'yicha topiladi.
/// * [removeWhiteBackground] — rasm chetiga TUTASHGAN oq fonni shaffof qiladi. Mahsulotning o'zidagi oq
///   joylar (masalan oq qadoq) chetga soya/qirra bilan ajralgan bo'lsa saqlanadi.
/// Natija — PNG (shaffoflik bilan), bo'sh chetlari qirqilgan.

/// Piksel «fon oqi»mi: hamma kanal [minLevel] dan yuqori va rangsiz (kulrang/oq).
bool _isWhite(img.Pixel p, int minLevel) {
  final r = p.r.toInt(), g = p.g.toInt(), b = p.b.toInt();
  final lo = r < g ? (r < b ? r : b) : (g < b ? g : b);
  final hi = r > g ? (r > b ? r : b) : (g > b ? g : b);
  return lo >= minLevel && hi - lo <= 12;
}

img.Image _decode(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException('Rasmni o‘qib bo‘lmadi');
  }
  return decoded.numChannels == 4 ? decoded : decoded.convert(numChannels: 4);
}

/// Oq fonni olib tashlaydi va PNG qaytaradi. [minLevel] — 0..255, qanchalik oq piksel fon deb olinadi.
Uint8List removeWhiteBackground(Uint8List bytes, {int minLevel = 238}) =>
    Uint8List.fromList(img.encodePng(_removeWhite(_decode(bytes), minLevel)));

img.Image _removeWhite(img.Image src, int minLevel) {
  final w = src.width, h = src.height;
  final bg = Uint8List(w * h); // 1 — fon
  final queue = Queue<int>();
  void seed(int x, int y) {
    final i = y * w + x;
    if (bg[i] == 0 && _isWhite(src.getPixel(x, y), minLevel)) {
      bg[i] = 1;
      queue.add(i);
    }
  }

  for (var x = 0; x < w; x++) {
    seed(x, 0);
    seed(x, h - 1);
  }
  for (var y = 0; y < h; y++) {
    seed(0, y);
    seed(w - 1, y);
  }
  while (queue.isNotEmpty) {
    final i = queue.removeFirst();
    final x = i % w, y = i ~/ w;
    if (x > 0) seed(x - 1, y);
    if (x < w - 1) seed(x + 1, y);
    if (y > 0) seed(x, y - 1);
    if (y < h - 1) seed(x, y + 1);
  }

  final out = img.Image(width: w, height: h, numChannels: 4);
  var minX = w, minY = h, maxX = -1, maxY = -1;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = src.getPixel(x, y);
      final i = y * w + x;
      var a = p.a.toInt();
      if (bg[i] == 1) {
        a = 0;
      } else {
        // Chegara yumshoq bo'lsin: fon bilan qo'shni och piksellar yarim shaffof
        final nearBg = (x > 0 && bg[i - 1] == 1) ||
            (x < w - 1 && bg[i + 1] == 1) ||
            (y > 0 && bg[i - w] == 1) ||
            (y < h - 1 && bg[i + w] == 1);
        if (nearBg && _isWhite(p, minLevel - 25)) a = (a * 0.5).round();
        if (a > 0) {
          if (x < minX) minX = x;
          if (y < minY) minY = y;
          if (x > maxX) maxX = x;
          if (y > maxY) maxY = y;
        }
      }
      out.setPixelRgba(x, y, p.r, p.g, p.b, a);
    }
  }
  if (maxX < 0) return out; // hammasi fon — o'zgarishsiz qoldiramiz
  const pad = 4;
  final x0 = (minX - pad).clamp(0, w - 1), y0 = (minY - pad).clamp(0, h - 1);
  final x1 = (maxX + pad).clamp(0, w - 1), y1 = (maxY + pad).clamp(0, h - 1);
  return img.copyCrop(out,
      x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1);
}

/// Rasmni chap (old) va o'ng (orqa) qismga bo'ladi. [removeBackground] — har biridan oq fonni olib tashlash.
(Uint8List front, Uint8List back) splitFrontBack(Uint8List bytes,
    {bool removeBackground = true, int minLevel = 238}) {
  final src = _decode(bytes);
  final cut = _splitColumn(src, minLevel);
  var left = img.copyCrop(src, x: 0, y: 0, width: cut, height: src.height);
  var right = img.copyCrop(src,
      x: cut, y: 0, width: src.width - cut, height: src.height);
  if (removeBackground) {
    left = _removeWhite(left, minLevel);
    right = _removeWhite(right, minLevel);
  }
  return (
    Uint8List.fromList(img.encodePng(left)),
    Uint8List.fromList(img.encodePng(right)),
  );
}

/// O'rtadagi (30–70% oralig'idagi) eng oq ustun — ikki tomon orasidagi bo'shliq.
int _splitColumn(img.Image src, int minLevel) {
  final w = src.width, h = src.height;
  final from = (w * 0.3).round(), to = (w * 0.7).round();
  final step = h > 400 ? h ~/ 400 : 1;
  var best = w ~/ 2, bestScore = -1;
  for (var x = from; x <= to; x++) {
    var white = 0;
    for (var y = 0; y < h; y += step) {
      if (_isWhite(src.getPixel(x, y), minLevel)) white++;
    }
    // Teng bo'lsa — o'rtaga yaqinrog'i
    if (white > bestScore ||
        (white == bestScore && (x - w / 2).abs() < (best - w / 2).abs())) {
      bestScore = white;
      best = x;
    }
  }
  return best.clamp(1, w - 1);
}

/// `compute()` uchun (alohida oqimda ishlaydi, ilova qotmaydi).
Uint8List removeWhiteBackgroundJob(Uint8List bytes) =>
    removeWhiteBackground(bytes);

List<Uint8List> splitFrontBackJob(Uint8List bytes) {
  final (f, b) = splitFrontBack(bytes);
  return [f, b];
}

/// Mahsulot qirrasining rangi (ARGB): rasmdagi mahsulotning chap va o'ng chetidagi piksellar o'rtachasi.
/// 3D ko'rinishda qutining yon tomonlari shu rangda chiziladi. Topilmasa — null.
int? edgeColorJob(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final src =
      decoded.width > 160 ? img.copyResize(decoded, width: 160) : decoded;
  final hasAlpha = src.numChannels == 4;
  bool opaque(img.Pixel p) => hasAlpha
      ? p.a.toInt() > 200
      : !_isWhite(p, 246); // shaffofsiz rasmda oq fon chetlanadi
  var r = 0, g = 0, b = 0, n = 0;
  void take(img.Pixel p) {
    r += p.r.toInt();
    g += p.g.toInt();
    b += p.b.toInt();
    n++;
  }

  for (var y = 0; y < src.height; y++) {
    for (var x = 0; x < src.width; x++) {
      if (opaque(src.getPixel(x, y))) {
        take(src.getPixel((x + 2).clamp(0, src.width - 1), y));
        break;
      }
    }
    for (var x = src.width - 1; x >= 0; x--) {
      if (opaque(src.getPixel(x, y))) {
        take(src.getPixel((x - 2).clamp(0, src.width - 1), y));
        break;
      }
    }
  }
  if (n == 0) return null;
  return 0xFF000000 | ((r ~/ n) << 16) | ((g ~/ n) << 8) | (b ~/ n);
}
