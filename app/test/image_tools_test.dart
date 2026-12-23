import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stonex_erp/ui/studio/image_tools.dart';

/// Oq fon ustida ikkita «oq qadoq» (kulrang chiziq bilan o'ralgan), biri qora doirali.
Uint8List _sample() {
  final im = img.Image(width: 400, height: 200);
  img.fill(im, color: img.ColorRgb8(255, 255, 255));
  for (final x0 in [20, 220]) {
    img.fillRect(im,
        x1: x0,
        y1: 20,
        x2: x0 + 160,
        y2: 180,
        color: img.ColorRgb8(150, 150, 150));
    img.fillRect(im,
        x1: x0 + 3,
        y1: 23,
        x2: x0 + 157,
        y2: 177,
        color: img.ColorRgb8(250, 250, 250));
  }
  img.fillCircle(im,
      x: 100, y: 100, radius: 40, color: img.ColorRgb8(20, 20, 20));
  return Uint8List.fromList(img.encodePng(im));
}

void main() {
  test(
      'Oq fon olib tashlanadi, mahsulotning oq ichi saqlanadi, chetlar qirqiladi',
      () {
    final out = img.decodePng(removeWhiteBackground(_sample()))!;
    // Qirqilgan: ikki qadoq + 4 px chet
    expect(out.width, 360 + 1 + 8);
    expect(out.height, 160 + 1 + 8);
    expect(out.getPixel(0, 0).a, 0); // fon — shaffof
    expect(out.getPixel(out.width ~/ 2, out.height ~/ 2).a,
        0); // qadoqlar orasidagi fon
    final inside = out.getPixel(4 + 30, 4 + 150); // birinchi qadoqning oq ichi
    expect(inside.a, 255);
    expect(inside.r, 250);
  });

  test('Ikkiga bo‘linadi: chap — old (qora doirali), o‘ng — orqa', () {
    final (front, back) = splitFrontBack(_sample());
    final f = img.decodePng(front)!, b = img.decodePng(back)!;
    expect((f.width, f.height), (161 + 8, 161 + 8));
    expect((b.width, b.height), (161 + 8, 161 + 8));
    // Old tomonda doira bor, orqada yo'q
    expect(f.getPixel(f.width ~/ 2, f.height ~/ 2).r, 20);
    expect(b.getPixel(b.width ~/ 2, b.height ~/ 2).r, 250);
    expect(f.getPixel(0, 0).a, 0);
  });

  test('Qirra rangi mahsulot chetidan olinadi (3D yon tomonlari uchun)', () {
    final im = img.Image(width: 120, height: 80, numChannels: 4);
    img.fillRect(im,
        x1: 20,
        y1: 10,
        x2: 100,
        y2: 70,
        color: img.ColorRgba8(200, 30, 30, 255));
    final c = edgeColorJob(Uint8List.fromList(img.encodePng(im)))!;
    expect((c >> 16) & 0xFF, 200);
    expect((c >> 8) & 0xFF, 30);
    expect(c & 0xFF, 30);
    expect(edgeColorJob(Uint8List.fromList([1, 2, 3])), isNull);
  });
}
