import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../data/api_client.dart';
import '../../domain/studio_models.dart';
import 'image_tools.dart';
import 'studio_theme.dart';

/// Studio bosh sahifasi: mahsulotlar lentasi, 3D ko'rinish, old/orqa rasmlari
/// va kafel / kerama granit qanday yotqizilishi (qatlamlar).
class StudioShowcase extends StatefulWidget {
  const StudioShowcase({
    super.key,
    required this.load,
    this.onOpenCatalog,
    this.fullBleed = false,
    this.initialProductId,
    this.onFullscreen,
    this.onClose,
  });

  /// To'liq ekran rejimi: mahsulot butun maydonni egallaydi, lenta pastda rasm ustida.
  final bool fullBleed;

  /// Shu mahsulotdan boshlanadi (to'liq ekranga o'tganda tanlangani saqlanadi).
  final int? initialProductId;

  /// «To'liq ekran» tugmasi: tanlangan mahsulot raqami bilan.
  final void Function(int productId)? onFullscreen;

  /// To'liq ekrandan chiqish («×» tugmasi, Esc).
  final VoidCallback? onClose;

  final Future<List<StudioCatalogItem>> Function() load;

  /// Rasmi yo'q mahsulot uchun «Katalogda rasm qo'shish» tugmasi
  final VoidCallback? onOpenCatalog;

  @override
  State<StudioShowcase> createState() => _StudioShowcaseState();
}

class _StudioShowcaseState extends State<StudioShowcase> {
  static const _tileWidth = 168.0;
  final _strip = ScrollController();
  List<StudioCatalogItem>? _items;
  Object? _error;
  int _index = 0;
  bool _photoMode =
      true; // to'liq ekranda: true — rasm butun ekranda, false — 3D
  bool _back = false; // rasm rejimida orqa tomoni

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _strip.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await widget.load();
      // Rasmi borlari oldinda: ko'rgazma bo'sh ko'rinmasin
      list.sort((a, b) {
        final ra = _score(a), rb = _score(b);
        return ra != rb ? rb.compareTo(ra) : a.name.compareTo(b.name);
      });
      if (mounted) {
        setState(() {
          _items = list;
          final start =
              list.indexWhere((p) => p.productId == widget.initialProductId);
          if (start >= 0) _index = start;
        });
        if (_index > 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _select(_index));
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  static int _score(StudioCatalogItem p) =>
      (_ok(p.primaryImage) ? 2 : 0) + (_ok(p.backImageUrl) ? 1 : 0);

  void _select(int i) {
    final items = _items;
    if (items == null || items.isEmpty) return;
    final next = (i + items.length) % items.length;
    setState(() {
      _index = next;
      _back = false;
    });
    if (_strip.hasClients) {
      final pos = _strip.position;
      final target =
          (next * (_tileWidth + 10) - (pos.viewportDimension - _tileWidth) / 2)
              .clamp(0.0, pos.maxScrollExtent);
      _strip.animateTo(target,
          duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (_error != null) {
      return _Frame(
        child: Column(children: [
          Text('Mahsulotlarni yuklab bo‘lmadi',
              style: TextStyle(color: context.mutedColor)),
          const SizedBox(height: 10),
          OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Qayta urinish')),
        ]),
      );
    }
    if (items == null) {
      return const _Frame(
          height: 320, child: Center(child: CircularProgressIndicator()));
    }
    if (items.isEmpty) {
      return _Frame(
          child: Text('Katalogda hali mahsulot yo‘q',
              style: TextStyle(color: context.mutedColor)));
    }
    final p = items[_index.clamp(0, items.length - 1)];
    final usage = UsageLayers.forCategory(p.category);
    if (widget.fullBleed) return _buildFullBleed(context, items, p);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStrip(context, items),
        const SizedBox(height: 16),
        LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth >= 980;
          final stage = _Stage(
            key: ValueKey(p.productId),
            product: p,
            onPrev: () => _select(_index - 1),
            onNext: () => _select(_index + 1),
            position: '${_index + 1} / ${items.length}',
          );
          final views = _Views(product: p, onOpenCatalog: widget.onOpenCatalog);
          if (!wide) {
            return Column(children: [stage, const SizedBox(height: 14), views]);
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 5, child: stage),
              const SizedBox(width: 16),
              Expanded(flex: 3, child: views),
            ],
          );
        }),
        if (usage != null) ...[
          const SizedBox(height: 16),
          _UsagePanel(
              key: ValueKey('usage-${p.productId}'), product: p, usage: usage),
        ],
      ],
    );
  }

  /// To'liq ekran: mahsulot (rasm yoki 3D) butun maydonda, lenta va boshqaruv rasm ustida.
  Widget _buildFullBleed(BuildContext context, List<StudioCatalogItem> items,
      StudioCatalogItem p) {
    const stripSpace = 128.0;
    Widget pill(String label, bool sel, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Material(
            color:
                sel ? StudioColors.gold : Colors.black.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(2),
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Text(label,
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: sel ? Colors.black : Colors.white)),
              ),
            ),
          ),
        );
    final hasBack = _ok(p.backImageUrl);
    final stage = Stack(
      fit: StackFit.expand,
      children: [
        _Stage(
          key: ValueKey('full-${p.productId}'),
          product: p,
          onPrev: () => _select(_index - 1),
          onNext: () => _select(_index + 1),
          position: '${_index + 1} / ${items.length}',
          fullBleed: true,
          topInset: stripSpace,
          showArrows: false,
          photoMode: _photoMode,
          photoUrl: _back && hasBack ? p.backImageUrl : p.primaryImage,
        ),
        // Rejim: rasm butun ekranda yoki 3D
        Positioned(
          left: 18,
          top: stripSpace + 34,
          child: Row(children: [
            pill('Rasm', _photoMode, () => setState(() => _photoMode = true)),
            pill('3D', !_photoMode, () => setState(() => _photoMode = false)),
            if (_photoMode) ...[
              const SizedBox(width: 10),
              pill('Old', !_back, () => setState(() => _back = false)),
              if (hasBack)
                pill('Orqa', _back, () => setState(() => _back = true)),
            ],
          ]),
        ),
        Positioned(
          right: 14,
          top: stripSpace + 30,
          child: Row(children: [
            if (widget.onFullscreen != null)
              _roundButton(Icons.fullscreen_rounded, 'To‘liq ekran',
                  () => widget.onFullscreen!(p.productId)),
            if (widget.onClose != null)
              _roundButton(
                  Icons.close_rounded, 'Chiqish (Esc)', widget.onClose!),
          ]),
        ),
        // Mahsulotlar lentasi — tepada, kartalari shaffof
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xCC000000), Color(0x00000000)],
              ),
            ),
            child: _buildStrip(context, items, overlay: true),
          ),
        ),
      ],
    );
    // O'q tugmalari yo'q: ← → klavishlari, ro'yxatni bosish/surish, rasmni barmoq bilan surish
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _select(_index - 1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _select(_index + 1),
      },
      child: Focus(
        autofocus: true,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: _photoMode
              ? (d) {
                  final v = d.primaryVelocity ?? 0;
                  if (v.abs() > 300) _select(_index + (v < 0 ? 1 : -1));
                }
              : null,
          child: stage,
        ),
      ),
    );
  }

  Widget _roundButton(IconData icon, String tip, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Material(
          color: Colors.black.withValues(alpha: 0.45),
          shape: const CircleBorder(),
          child: IconButton(
            tooltip: tip,
            onPressed: onTap,
            icon: Icon(icon, color: Colors.white),
          ),
        ),
      );

  Widget _buildStrip(BuildContext context, List<StudioCatalogItem> items,
      {bool overlay = false}) {
    Widget arrow(IconData icon, String tip, VoidCallback onTap) => SizedBox(
          width: 40,
          height: 96,
          child: OutlinedButton(
            onPressed: onTap,
            style: OutlinedButton.styleFrom(
              padding: EdgeInsets.zero,
              side: BorderSide(color: context.goldBorder),
              foregroundColor: context.goldInk,
            ),
            child: Tooltip(message: tip, child: Icon(icon, size: 20)),
          ),
        );

    return Row(
      children: [
        if (!overlay) ...[
          arrow(Icons.chevron_left_rounded, 'Oldingi mahsulot',
              () => _select(_index - 1)),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: SizedBox(
            height: 96,
            // Kompyuterda: g'ildirak bilan yonga suriladi, sichqoncha bilan sudrash mumkin
            child: Listener(
              onPointerSignal: (e) {
                if (e is PointerScrollEvent && _strip.hasClients) {
                  final pos = _strip.position;
                  final d = e.scrollDelta.dy != 0
                      ? e.scrollDelta.dy
                      : e.scrollDelta.dx;
                  _strip
                      .jumpTo((pos.pixels + d).clamp(0.0, pos.maxScrollExtent));
                }
              },
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context)
                    .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
                child: ListView.separated(
                  controller: _strip,
                  scrollDirection: Axis.horizontal,
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, i) {
                    final p = items[i];
                    final sel = i == _index;
                    return InkWell(
                      key: ValueKey('strip-${p.productId}'),
                      onTap: () => _select(i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        width: _tileWidth,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          // To'liq ekranda kartalar shaffof (oq emas), tanlangani tilla chiziq bilan
                          color: overlay
                              ? (sel
                                  ? StudioColors.gold.withValues(alpha: 0.18)
                                  : Colors.transparent)
                              : (sel
                                  ? Color.alphaBlend(
                                      context.goldWash, context.cardColor)
                                  : context.cardColor),
                          borderRadius: BorderRadius.circular(2),
                          border: Border.all(
                              color: overlay
                                  ? (sel ? StudioColors.gold : Colors.white24)
                                  : (sel ? context.gold : context.borderColor),
                              width: sel ? 1.6 : 1),
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 54,
                              height: 78,
                              child: _Photo(url: p.primaryImage, compact: true),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    (p.category ?? '').toUpperCase(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 9,
                                        letterSpacing: 1.2,
                                        color: overlay
                                            ? StudioColors.gold
                                            : context.goldInk),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(p.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: overlay
                                          ? studioHeading(context, 13.5)
                                              .copyWith(color: Colors.white)
                                          : studioHeading(context, 13.5)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
        if (!overlay) ...[
          const SizedBox(width: 10),
          arrow(Icons.chevron_right_rounded, 'Keyingi mahsulot',
              () => _select(_index + 1)),
        ],
      ],
    );
  }
}

/// Faqat testlar uchun: manzil -> rasm baytlari (tarmoqsiz ko'rsatish).
@visibleForTesting
final Map<String, Uint8List> debugStudioImages = {};

bool _ok(String? url) {
  final u = (url ?? '').trim();
  return u.startsWith('http') ||
      u.startsWith('/uploads/') ||
      u.startsWith('uploads/');
}

class _Frame extends StatelessWidget {
  const _Frame({required this.child, this.height});
  final Widget child;
  final double? height;

  @override
  Widget build(BuildContext context) => Container(
        height: height,
        width: double.infinity,
        padding: const EdgeInsets.all(28),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.cardColor,
          borderRadius: BorderRadius.circular(2),
          border: Border.all(color: context.borderColor),
        ),
        child: child,
      );
}

/// Serverdagi rasm; bo'lmasa toshga o'xshash bo'sh fon.
class _Photo extends StatelessWidget {
  const _Photo(
      {required this.url,
      this.compact = false,
      this.fit = BoxFit.cover,
      this.label,
      this.cacheWidth});
  final String? url;
  final bool compact;
  final BoxFit fit;
  final String? label;

  /// Rasmni shu kenglikda (px) yuklash — xotira va chizishni yengillashtiradi.
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) {
    final empty = Container(
      color: context.stageColor,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: compact
          ? Icon(Icons.image_not_supported_outlined,
              size: 18, color: context.mutedColor)
          : Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.image_not_supported_outlined,
                  size: 28, color: context.mutedColor),
              if (label != null) ...[
                const SizedBox(height: 6),
                Text(label!,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: context.mutedColor)),
              ],
            ]),
    );
    if (!_ok(url)) return empty;
    final testBytes = debugStudioImages[url];
    if (testBytes != null) {
      return Image.memory(testBytes,
          fit: fit, width: double.infinity, height: double.infinity);
    }
    return Image.network(
      ApiClient.resolveUrl(url),
      fit: fit,
      width: double.infinity,
      height: double.infinity,
      cacheWidth: cacheWidth ?? (compact ? 160 : null),
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => empty,
    );
  }
}

/// O'lchamlar matnidan («60x120 sm • qalinlik 2 sm») bo'yi, eni va qalinligi.
({double length, double width, double thickness}) parseStudioSize(
    String? dims, String? category) {
  final s = (dims ?? '').toLowerCase().replaceAll(',', '.');
  final m = RegExp(r'(\d+(?:\.\d+)?)\s*[x×]\s*(\d+(?:\.\d+)?)').firstMatch(s);
  final t = RegExp(r'qalinlik\s*(\d+(?:\.\d+)?)').firstMatch(s);
  final cat = (category ?? '').toLowerCase();
  final defThick =
      cat.contains('kafel') ? 0.8 : (cat.contains('kerama') ? 1.0 : 2.0);
  return (
    length: double.tryParse(m?.group(1) ?? '') ?? 60,
    width: double.tryParse(m?.group(2) ?? '') ?? 60,
    thickness: double.tryParse(t?.group(1) ?? '') ?? defThick,
  );
}

class _Stage extends StatelessWidget {
  const _Stage({
    super.key,
    required this.product,
    required this.onPrev,
    required this.onNext,
    required this.position,
    this.fullBleed = false,
    this.photoUrl,
    this.photoMode = false,
    this.topInset = 0,
    this.showArrows = true,
  });
  final StudioCatalogItem product;
  final VoidCallback onPrev, onNext;
  final String position;

  /// To'liq ekran: balandlik cheklanmaydi.
  final bool fullBleed;

  /// Berilsa, 3D o'rniga shu rasm butun maydonda (nisbati saqlanib) ko'rsatiladi.
  final String? photoUrl;

  /// Rasm rejimi: rasm bo'lmasa ham 3D ga o'tilmaydi, «Rasm yuklanmagan» ko'rsatiladi.
  final bool photoMode;

  /// Tepada lenta uchun joy (to'liq ekranda lenta tepada).
  final double topInset;

  /// Rasm o'rtasidagi ‹ › tugmalari (to'liq ekranda yo'q).
  final bool showArrows;

  @override
  Widget build(BuildContext context) {
    final p = product;
    Widget side(IconData icon, VoidCallback onTap, String tip) => Material(
          color: Colors.black.withValues(alpha: 0.35),
          shape: const CircleBorder(),
          child: IconButton(
            tooltip: tip,
            onPressed: onTap,
            icon: Icon(icon, color: Colors.white),
          ),
        );

    const b = 0.0;
    return Container(
      height: fullBleed ? null : 480,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: StudioColors.night,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: context.goldBorder),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Orqa fon: mahsulotning o'z rasmi, xiralashtirilgan
          if (_ok(p.primaryImage))
            Opacity(
              opacity: 0.45,
              child: RepaintBoundary(
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                  // Xira fon uchun kichik nusxa yetarli: katta rasmni xiralashtirish og'ir
                  child: _Photo(url: p.primaryImage, cacheWidth: 240),
                ),
              ),
            ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -0.2),
                radius: 1.0,
                colors: [Color(0x22D4AF37), Color(0xCC080808)],
              ),
            ),
          ),
          // Polga tushgan soya
          if (!photoMode)
            const Align(
              alignment: Alignment(0, 0.72),
              child: SizedBox(
                width: 300,
                height: 40,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                        colors: [Color(0x99000000), Color(0x00000000)]),
                  ),
                ),
              ),
            ),
          Positioned.fill(
            top: (fullBleed ? 90 : 46) + topInset,
            bottom: 70 + b,
            left: fullBleed ? 70 : 0,
            right: fullBleed ? 70 : 0,
            child: photoMode
                ? (_ok(photoUrl)
                    ? _Photo(url: photoUrl, fit: BoxFit.contain)
                    : const Center(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.image_not_supported_outlined,
                              size: 42, color: Colors.white38),
                          SizedBox(height: 8),
                          Text(
                              'Rasm yuklanmagan — «3D» ni tanlang yoki katalogga rasm qo‘shing',
                              style: TextStyle(
                                  color: Colors.white54, fontSize: 13)),
                        ]),
                      ))
                : Product3DViewer(product: p, large: fullBleed),
          ),
          Positioned(
            left: 18,
            top: 16 + topInset,
            child: Text(photoMode ? 'MAHSULOT RASMI' : '3D KO‘RINISH',
                style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 2.4,
                    color: StudioColors.gold.withValues(alpha: 0.95))),
          ),
          Positioned(
            right: 18,
            top: 14 + topInset,
            child: Text(position,
                style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ),
          if (showArrows) ...[
            Positioned(
              left: 10,
              top: 0,
              bottom: 60 + b,
              child: Center(
                  child: side(Icons.chevron_left_rounded, onPrev, 'Oldingi')),
            ),
            Positioned(
              right: 10,
              top: 0,
              bottom: 60 + b,
              child: Center(
                  child: side(Icons.chevron_right_rounded, onNext, 'Keyingi')),
            ),
          ],
          Positioned(
            left: 20,
            right: 20,
            bottom: 16 + b,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: studioHeading(context, 22)
                              .copyWith(color: Colors.white)),
                      const SizedBox(height: 2),
                      Text(
                        [p.category, p.dimensions, p.color]
                            .where((x) => (x ?? '').trim().isNotEmpty)
                            .join(' • '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12.5, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                if (!photoMode)
                  const Text('Aylantirish uchun suring',
                      style: TextStyle(fontSize: 11, color: Colors.white54)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Plitani 3D quti qilib chizadi: old, orqa va 4 ta qirra. Sichqoncha/barmoq bilan aylanadi.
class Product3DViewer extends StatefulWidget {
  const Product3DViewer({super.key, required this.product, this.large = false});
  final StudioCatalogItem product;

  /// To'liq ekranda plita 300 px bilan cheklanmaydi.
  final bool large;

  @override
  State<Product3DViewer> createState() => _Product3DViewerState();
}

class _Product3DViewerState extends State<Product3DViewer>
    with SingleTickerProviderStateMixin {
  double _rx = -0.28, _ry = 0.62;
  late final AnimationController _anim = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 650));
  double _fromX = 0, _fromY = 0, _toX = 0, _toY = 0;

  // Qirra rangi rasmdan olinadi (har rasm uchun bir marta)
  static final Map<String, int?> _edgeCache = {};
  Color? _edgeColor;

  Future<void> _loadEdgeColor() async {
    final url = widget.product.primaryImage;
    if (!_ok(url)) return;
    if (_edgeCache.containsKey(url)) {
      final c = _edgeCache[url];
      setState(() => _edgeColor = c == null ? null : Color(c));
      return;
    }
    try {
      final res = await http.get(Uri.parse(ApiClient.resolveUrl(url)));
      if (res.statusCode != 200) return;
      final c = await compute(edgeColorJob, res.bodyBytes);
      _edgeCache[url!] = c;
      if (mounted && widget.product.primaryImage == url) {
        setState(() => _edgeColor = c == null ? null : Color(c));
      }
    } catch (_) {
      // rang topilmasa — odatiy kulrang qirra
    }
  }

  @override
  void didUpdateWidget(covariant Product3DViewer old) {
    super.didUpdateWidget(old);
    if (old.product.primaryImage != widget.product.primaryImage) {
      _edgeColor = null;
      _loadEdgeColor();
    }
  }

  @override
  void initState() {
    super.initState();
    _loadEdgeColor();
    _anim.addListener(() {
      final t = Curves.easeInOutCubic.transform(_anim.value);
      setState(() {
        _rx = _fromX + (_toX - _fromX) * t;
        _ry = _fromY + (_toY - _fromY) * t;
      });
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  void _turnTo(double x, double y) {
    // Eng qisqa yo'l bilan aylanish
    const twoPi = 2 * math.pi;
    var target = y;
    while (target - _ry > math.pi) {
      target -= twoPi;
    }
    while (_ry - target > math.pi) {
      target += twoPi;
    }
    _fromX = _rx;
    _fromY = _ry;
    _toX = x;
    _toY = target;
    _anim.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    final size = parseStudioSize(p.dimensions, p.category);
    return LayoutBuilder(builder: (context, c) {
      // Ekranga sig'adigan o'lcham (plita nisbati saqlanadi)
      final maxW =
          widget.large ? c.maxWidth * 0.6 : math.min(c.maxWidth * 0.5, 300.0);
      final maxH = c.maxHeight * 0.78;
      var w = maxW;
      var h = w * size.length / size.width;
      if (h > maxH) {
        h = maxH;
        w = h * size.width / size.length;
      }
      final d = (w * size.thickness / size.width).clamp(9.0, 34.0);

      final front = _ok(p.primaryImage) ? p.primaryImage : null;
      final back = _ok(p.backImageUrl) ? p.backImageUrl : null;
      final edge = _ok(p.sideImageUrl) ? p.sideImageUrl : null;

      final view = Matrix4.identity()
        ..setEntry(3, 2, 0.0011)
        ..rotateX(_rx)
        ..rotateY(_ry);

      // (ko'rinish matritsasi, yuz kengligi, yuz balandligi, yuz mazmuni)
      final faces = <(Matrix4, double, double, Widget)>[
        (
          Matrix4.translationValues(0, 0, -d / 2),
          w,
          h,
          _face(front, null, StudioColors.goldDeep)
        ),
        (
          Matrix4.translationValues(0, 0, d / 2)..rotateY(math.pi),
          w,
          h,
          _face(back ?? front, back == null ? 'Orqa rasmi yo‘q' : null,
              const Color(0xFF4A4436),
              dim: back == null)
        ),
        (
          Matrix4.translationValues(w / 2, 0, 0)..rotateY(-math.pi / 2),
          d,
          h,
          _edge(edge, vertical: false)
        ),
        (
          Matrix4.translationValues(-w / 2, 0, 0)..rotateY(math.pi / 2),
          d,
          h,
          _edge(edge, vertical: false)
        ),
        (
          Matrix4.translationValues(0, -h / 2, 0)..rotateX(-math.pi / 2),
          w,
          d,
          _edge(edge, vertical: true)
        ),
        (
          Matrix4.translationValues(0, h / 2, 0)..rotateX(math.pi / 2),
          w,
          d,
          _edge(edge, vertical: true)
        ),
      ];

      final visible = <(double, Widget)>[];
      if (front != null) {
        // Rasmli mahsulot — quti emas, YAXLIT JISM: mahsulot shakli qatlam-qatlam qalinlikka
        // cho'ziladi, yon tomonlari mahsulot qirrasi bo'ylab boradi (shaffof fonli rasmda
        // «shisha quti» ko'rinishi bo'lmaydi).
        visible.addAll(_solidLayers(view, front, back, w, h, d));
      }
      for (final (local, fw, fh, child) in front != null
          ? const <(Matrix4, double, double, Widget)>[]
          : faces) {
        final m = view.multiplied(local);
        // Yuzning tashqi normali (0,0,-1): kuzatuvchiga qarasa ko'rinadi
        // m * (0,0,-1) ning z qismi = -m[2][2]
        if (-m.entry(2, 2) >= -0.02) continue;
        final depth = m.entry(2, 3);
        visible.add((
          depth,
          Transform(
            alignment: Alignment.center,
            transform: m,
            child: SizedBox(width: fw, height: fh, child: child),
          ),
        ));
      }
      visible.sort((a, b) => b.$1.compareTo(a.$1));

      return Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => _anim.stop(),
              onPanUpdate: (e) => setState(() {
                _ry += e.delta.dx * 0.012;
                _rx = (_rx - e.delta.dy * 0.012).clamp(-1.2, 1.2);
              }),
              child: Center(
                child: SizedBox(
                  width: w,
                  height: h,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [for (final f in visible) f.$2],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: 16,
            top: 0,
            child: Column(
              children: [
                _preset('Old', () => _turnTo(-0.05, 0)),
                _preset('Orqa', () => _turnTo(-0.05, math.pi)),
                _preset('Yon', () => _turnTo(-0.15, math.pi / 2 - 0.12)),
                _preset('3D', () => _turnTo(-0.28, 0.62)),
              ],
            ),
          ),
        ],
      );
    });
  }

  Widget _preset(String label, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: SizedBox(
          width: 52,
          height: 28,
          child: OutlinedButton(
            onPressed: onTap,
            style: OutlinedButton.styleFrom(
              padding: EdgeInsets.zero,
              foregroundColor: Colors.white,
              side: const BorderSide(color: Color(0x66D4AF37)),
              backgroundColor: Colors.black.withValues(alpha: 0.3),
              textStyle: const TextStyle(fontSize: 11.5),
            ),
            child: Text(label),
          ),
        ),
      );

  Widget _face(String? url, String? note, Color fallback, {bool dim = false}) {
    return DecoratedBox(
      decoration: BoxDecoration(
        // Rasm bo'lsa tagida rang yo'q: foni olib tashlangan (shaffof) rasm atrofida
        // tilla hoshiya ko'rinib qolmasin. Rang faqat rasmi yo'q yuz uchun.
        color: url != null ? Colors.transparent : fallback,
        border: Border.all(color: const Color(0x33FFFFFF), width: 0.6),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (url != null) _Photo(url: url),
          if (dim) const ColoredBox(color: Color(0xB3000000)),
          if (url == null || note != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Text(note ?? 'Rasm yo‘q',
                    textAlign: TextAlign.center,
                    style:
                        const TextStyle(color: Colors.white70, fontSize: 12)),
              ),
            ),
        ],
      ),
    );
  }

  /// Rasmli mahsulot uchun yaxlit jism: old rasm, orqa rasm va oralarida mahsulot shaklidagi
  /// qirra rangli qatlamlar (o'rtasi yorug', chetlari qorong'iroq — bukilgan qirra kabi).
  List<(double, Widget)> _solidLayers(
      Matrix4 view, String front, String? back, double w, double h, double d) {
    final base = _edgeColor ?? const Color(0xFF8C8577);
    Widget silhouette(String url, Color c) => ColorFiltered(
          colorFilter: ColorFilter.mode(c, BlendMode.srcIn),
          child: _Photo(url: url, fit: BoxFit.contain),
        );
    final out = <(double, Widget)>[];
    void add(Matrix4 local, Widget child) {
      final m = view.multiplied(local);
      out.add((
        m.entry(2, 3),
        Transform(
          alignment: Alignment.center,
          transform: m,
          child: SizedBox(width: w, height: h, child: child),
        ),
      ));
    }

    final n = (d / 1.6).round().clamp(6, 24);
    for (var i = 1; i < n; i++) {
      final t = ((i / n) - 0.5).abs() * 2; // 0 — o'rtada, 1 — chetlarda
      final c = Color.lerp(Color.lerp(base, Colors.white, 0.10)!,
          Color.lerp(base, Colors.black, 0.30)!, t)!;
      add(Matrix4.translationValues(0, 0, -d / 2 + d * i / n),
          silhouette(front, c));
    }
    // Old va orqa: faqat kuzatuvchiga qaragani chiziladi
    final frontM = Matrix4.translationValues(0, 0, -d / 2);
    final backM = Matrix4.translationValues(0, 0, d / 2)..rotateY(math.pi);
    if (-view.multiplied(frontM).entry(2, 2) < -0.02) {
      add(frontM, _Photo(url: front, fit: BoxFit.contain));
    }
    if (-view.multiplied(backM).entry(2, 2) < -0.02) {
      add(
          backM,
          back != null
              ? _Photo(url: back, fit: BoxFit.contain)
              : Transform.flip(
                  flipX: true,
                  child: silhouette(
                      front, Color.lerp(base, Colors.black, 0.35)!)));
    }
    return out;
  }

  /// Qutining yon tomoni: rasmi bo'lsa o'sha rasm, bo'lmasa mahsulot qirrasi rangida,
  /// o'rtasi yorug' chetlari qorong'iroq — yarim doira kabi bukilgan qirra ko'rinishi.
  Widget _edge(String? url, {required bool vertical}) {
    if (url != null) return _Photo(url: url);
    final base = _edgeColor ?? const Color(0xFF8C8577);
    Color shade(double t) => Color.lerp(base, Colors.black, t)!;
    Color light(double t) => Color.lerp(base, Colors.white, t)!;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
          end: vertical ? Alignment.bottomCenter : Alignment.centerRight,
          colors: [
            shade(0.32),
            shade(0.08),
            light(0.12),
            shade(0.08),
            shade(0.32)
          ],
          stops: const [0, 0.25, 0.5, 0.75, 1],
        ),
      ),
    );
  }
}

class _Views extends StatelessWidget {
  const _Views({required this.product, this.onOpenCatalog});
  final StudioCatalogItem product;
  final VoidCallback? onOpenCatalog;

  @override
  Widget build(BuildContext context) {
    final p = product;
    Widget card(String title, String? url, String missing) => Container(
          decoration: BoxDecoration(
            color: context.cardColor,
            borderRadius: BorderRadius.circular(2),
            border: Border.all(color: context.borderColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                child: Text(title.toUpperCase(), style: studioEyebrow(context)),
              ),
              SizedBox(
                height: 188,
                child: _Photo(url: url, fit: BoxFit.contain, label: missing),
              ),
            ],
          ),
        );
    final noBack = !_ok(p.backImageUrl);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card('Old tomoni', p.primaryImage, 'Old tomoni rasmi yuklanmagan'),
        const SizedBox(height: 12),
        card('Orqa tomoni', p.backImageUrl, 'Orqa tomoni rasmi yuklanmagan'),
        if (noBack && onOpenCatalog != null) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: onOpenCatalog,
            icon: const Icon(Icons.add_photo_alternate_outlined, size: 16),
            label: const Text('Katalogda rasm qo‘shish'),
          ),
        ],
      ],
    );
  }
}

/// Bitta qatlam: nomi, taxminiy qalinligi, rangi va naqshi.
class UsageLayer {
  const UsageLayer(this.name, this.thickness, this.color, this.pattern);
  final String name;
  final String thickness;
  final Color color;
  final LayerPattern pattern;
}

enum LayerPattern { brick, concrete, membrane, adhesive, product }

class UsageLayers {
  const UsageLayers(this.title, this.subtitle, this.wall, this.layers);
  final String title;
  final String subtitle;

  /// true: devorga (qatlamlar yonma-yon), false: polga (ustma-ust)
  final bool wall;

  /// Ichkaridan tashqariga (asosdan mahsulotgacha)
  final List<UsageLayer> layers;

  static UsageLayers? forCategory(String? category) {
    final c = (category ?? '').toLowerCase();
    if (c.contains('kerama') || c.contains('keramogranit')) {
      return const UsageLayers(
        'Kerama granit polga qanday yotqiziladi',
        'Beton asosdan boshlab qatlamlar (taxminiy qalinliklar)',
        false,
        [
          UsageLayer('Beton asos (styajka)', '30–50 mm', Color(0xFF9A968E),
              LayerPattern.concrete),
          UsageLayer('Gidroizolyatsiya', '1–2 mm', Color(0xFF2E6FA8),
              LayerPattern.membrane),
          UsageLayer('Plitka kleyi', '5–10 mm', Color(0xFFD9D4C7),
              LayerPattern.adhesive),
          UsageLayer('Kerama granit', '8–12 mm', StudioColors.goldDeep,
              LayerPattern.product),
        ],
      );
    }
    if (c.contains('kafel')) {
      return const UsageLayers(
        'Kafel devorga qanday yopishtiriladi',
        'Devordan boshlab qatlamlar (taxminiy qalinliklar)',
        true,
        [
          UsageLayer('Devor (g‘isht / beton)', '—', Color(0xFFA0583F),
              LayerPattern.brick),
          UsageLayer('Maxsus gidroizolyatsiya', '1–2 mm', Color(0xFF2E6FA8),
              LayerPattern.membrane),
          UsageLayer('Kafel kleyi', '3–6 mm', Color(0xFFD9D4C7),
              LayerPattern.adhesive),
          UsageLayer(
              'Kafel', '6–9 mm', StudioColors.goldDeep, LayerPattern.product),
        ],
      );
    }
    return null;
  }
}

class _UsagePanel extends StatefulWidget {
  const _UsagePanel({super.key, required this.product, required this.usage});
  final StudioCatalogItem product;
  final UsageLayers usage;

  @override
  State<_UsagePanel> createState() => _UsagePanelState();
}

class _UsagePanelState extends State<_UsagePanel> {
  bool _exploded = true;

  @override
  Widget build(BuildContext context) {
    final u = widget.usage;
    final legend = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < u.layers.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: u.layers[i].color,
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: Text('${i + 1}',
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 12)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    i == u.layers.length - 1
                        ? widget.product.name
                        : u.layers[i].name,
                    style: TextStyle(fontSize: 14, color: context.inkColor),
                  ),
                ),
                Text(u.layers[i].thickness,
                    style:
                        TextStyle(fontSize: 12.5, color: context.mutedColor)),
              ],
            ),
          ),
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: () => setState(() => _exploded = !_exploded),
          icon: Icon(_exploded ? Icons.compress_rounded : Icons.expand_rounded,
              size: 16),
          label:
              Text(_exploded ? 'Qatlamlarni yig‘ish' : 'Qatlamlarni ajratish'),
        ),
      ],
    );

    final diagram = SizedBox(
      height: 300,
      child: LayerStack(
        layers: u.layers,
        wall: u.wall,
        exploded: _exploded,
        productImage: _ok(widget.product.primaryImage)
            ? widget.product.primaryImage
            : null,
      ),
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: context.cardColor,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('QANDAY ISHLATILADI', style: studioEyebrow(context)),
          const SizedBox(height: 6),
          Text(u.title, style: studioHeading(context, 20)),
          const SizedBox(height: 2),
          Text(u.subtitle,
              style: TextStyle(fontSize: 12.5, color: context.mutedColor)),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (context, c) {
            if (c.maxWidth < 760) {
              return Column(
                  children: [diagram, const SizedBox(height: 12), legend]);
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(flex: 3, child: diagram),
                const SizedBox(width: 24),
                Expanded(flex: 2, child: legend),
              ],
            );
          }),
        ],
      ),
    );
  }
}

/// Qatlamlarni 3D tekisliklar qilib, bir-biridan ajratib ko'rsatadi.
class LayerStack extends StatelessWidget {
  const LayerStack({
    super.key,
    required this.layers,
    required this.wall,
    required this.exploded,
    this.productImage,
  });
  final List<UsageLayer> layers;
  final bool wall;
  final bool exploded;
  final String? productImage;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final side = math.min(c.maxHeight * 0.62, 190.0);
      final gap = exploded ? side * 0.42 : side * 0.07;
      final base = Matrix4.identity()..setEntry(3, 2, 0.0012);
      if (wall) {
        base
          ..rotateX(-0.12)
          ..rotateY(0.85);
      } else {
        base
          ..rotateX(1.0)
          ..rotateZ(0.7);
      }
      final n = layers.length;
      return Center(
        child: SizedBox(
          width: side,
          height: side,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (var i = 0; i < n; i++)
                TweenAnimationBuilder<double>(
                  key: ValueKey('layer-$i'),
                  tween: Tween(end: (i - (n - 1) / 2) * gap),
                  duration: const Duration(milliseconds: 450),
                  curve: Curves.easeOutCubic,
                  builder: (context, offset, child) => Transform(
                    alignment: Alignment.center,
                    // Asos uzoqda, mahsulot kuzatuvchiga eng yaqin
                    transform: base.multiplied(Matrix4.translationValues(
                        0, 0, wall ? -offset : offset)),
                    child: child,
                  ),
                  child: _LayerPlane(
                      layer: layers[i], index: i + 1, image: productImage),
                ),
            ],
          ),
        ),
      );
    });
  }
}

class _LayerPlane extends StatelessWidget {
  const _LayerPlane({required this.layer, required this.index, this.image});
  final UsageLayer layer;
  final int index;
  final String? image;

  @override
  Widget build(BuildContext context) {
    final isProduct = layer.pattern == LayerPattern.product;
    return Container(
      decoration: BoxDecoration(
        color: layer.color.withValues(alpha: isProduct ? 1 : 0.92),
        border:
            Border.all(color: Colors.white.withValues(alpha: 0.55), width: 1.2),
        boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 14)],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (isProduct && image != null)
            _Photo(url: image)
          else
            CustomPaint(painter: _PatternPainter(layer.pattern)),
          Align(
            alignment: Alignment.topLeft,
            child: Container(
              margin: const EdgeInsets.all(6),
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                  color: Color(0xCC000000), shape: BoxShape.circle),
              child: Text('$index',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }
}

class _PatternPainter extends CustomPainter {
  _PatternPainter(this.pattern);
  final LayerPattern pattern;

  @override
  void paint(Canvas canvas, Size s) {
    final line = Paint()
      ..color = const Color(0x59FFFFFF)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    switch (pattern) {
      case LayerPattern.brick:
        final rowH = s.height / 8;
        for (var r = 0; r < 8; r++) {
          final y = r * rowH;
          canvas.drawLine(Offset(0, y), Offset(s.width, y), line);
          final shift = r.isEven ? 0.0 : s.width / 6;
          for (var x = shift; x < s.width; x += s.width / 3) {
            canvas.drawLine(Offset(x, y), Offset(x, y + rowH), line);
          }
        }
      case LayerPattern.concrete:
        final dot = Paint()..color = Colors.black.withValues(alpha: 0.22);
        final rnd = math.Random(7);
        for (var i = 0; i < 160; i++) {
          canvas.drawCircle(
              Offset(rnd.nextDouble() * s.width, rnd.nextDouble() * s.height),
              rnd.nextDouble() * 1.8 + 0.4,
              dot);
        }
      case LayerPattern.membrane:
        for (var x = -s.height; x < s.width; x += 14) {
          canvas.drawLine(Offset(x, s.height), Offset(x + s.height, 0), line);
        }
      case LayerPattern.adhesive:
        // Tishli shpatel izlari
        final ridge = Paint()
          ..color = Colors.black.withValues(alpha: 0.18)
          ..strokeWidth = 4;
        for (var y = 8.0; y < s.height; y += 14) {
          canvas.drawLine(Offset(4, y), Offset(s.width - 4, y), ridge);
        }
      case LayerPattern.product:
        final grid = s.width / 2;
        for (var x = grid; x < s.width; x += grid) {
          canvas.drawLine(Offset(x, 0), Offset(x, s.height), line);
        }
        for (var y = grid; y < s.height; y += grid) {
          canvas.drawLine(Offset(0, y), Offset(s.width, y), line);
        }
    }
  }

  @override
  bool shouldRepaint(_PatternPainter old) => old.pattern != pattern;
}
