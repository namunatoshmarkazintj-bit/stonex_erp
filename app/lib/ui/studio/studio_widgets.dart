import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/api_client.dart';
import '../../data/studio_repository.dart';
import '../../domain/studio_models.dart';
import '../common.dart';

/// Rasmni kattalashtirib ko'rish dialogi
void showStudioImageZoom(BuildContext context, String imageUrl, {String? title}) {
  final resolved = ApiClient.resolveUrl(imageUrl);
  if (resolved.isEmpty) return;
  showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.black87,
      insetPadding: const EdgeInsets.all(20),
      child: Stack(
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (title != null && title.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 48, 8),
                  child: Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                ),
              Flexible(
                child: InteractiveViewer(
                  minScale: 0.5,
                  maxScale: 4.0,
                  child: Image.network(
                    resolved,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const Padding(
                      padding: EdgeInsets.all(40),
                      child: Icon(Icons.broken_image_rounded,
                          color: Colors.white54, size: 54),
                    ),
                  ),
                ),
              ),
            ],
          ),
          Positioned(
            top: 8,
            right: 8,
            child: IconButton(
              onPressed: () => Navigator.pop(ctx),
              icon: const Icon(Icons.close_rounded, color: Colors.white),
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Rasmni faylga saqlash (HTTP dan yuklab olish yoki tayyor baytlarni saqlash)
Future<void> saveImageUrlToDisk(
  BuildContext context,
  String imageUrl,
  String suggestedName,
) async {
  try {
    final resolved = ApiClient.resolveUrl(imageUrl);
    final uri = Uri.parse(resolved);
    final client = HttpClient();
    final req = await client.getUrl(uri);
    final res = await req.close();
    final chunks = <int>[];
    await for (final c in res) {
      chunks.addAll(c);
    }
    client.close();
    final bytes = Uint8List.fromList(chunks);
    final saveUri = await FilePicker.saveFile(
      dialogTitle: 'Rasmni saqlash',
      fileName: suggestedName,
      bytes: bytes,
    );
    if (saveUri != null) {
      if (context.mounted) {
        showMessage(context, 'Rasm saqlandi');
      }
    }
  } catch (e) {
    if (context.mounted) {
      showMessage(context, 'Yuklab olishda xatolik: $e', error: true);
    }
  }
}

/// Interactive Before / After Slider
class BeforeAfterSlider extends StatefulWidget {
  const BeforeAfterSlider({
    super.key,
    required this.beforeUrl,
    required this.afterUrl,
    this.height = 380,
  });

  final String beforeUrl;
  final String afterUrl;
  final double height;

  @override
  State<BeforeAfterSlider> createState() => _BeforeAfterSliderState();
}

class _BeforeAfterSliderState extends State<BeforeAfterSlider> {
  double _split = 0.5;

  @override
  Widget build(BuildContext context) {
    final beforeResolved = ApiClient.resolveUrl(widget.beforeUrl);
    final afterResolved = ApiClient.resolveUrl(widget.afterUrl);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final handleX = (width * _split).clamp(0.0, width);
        return GestureDetector(
          onHorizontalDragUpdate: (d) {
            setState(() {
              _split = (d.localPosition.dx / width).clamp(0.05, 0.95);
            });
          },
          onTapDown: (d) {
            setState(() {
              _split = (d.localPosition.dx / width).clamp(0.05, 0.95);
            });
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              width: width,
              height: widget.height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.network(
                    afterResolved,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Center(
                      child: Icon(Icons.image_not_supported_rounded, size: 48),
                    ),
                  ),
                  ClipRect(
                    clipper: _LeftSplitClipper(_split),
                    child: Image.network(
                      beforeResolved,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const Center(
                        child:
                            Icon(Icons.image_not_supported_rounded, size: 48),
                      ),
                    ),
                  ),
                  Positioned(
                    left: handleX - 1.5,
                    top: 0,
                    bottom: 0,
                    child: Container(width: 3, color: AppColors.neonLime),
                  ),
                  Positioned(
                    left: handleX - 18,
                    top: widget.height / 2 - 18,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: AppColors.neonLime,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.compare_arrows_rounded,
                        color: AppColors.ink,
                        size: 20,
                      ),
                    ),
                  ),
                  Positioned(
                    top: 12,
                    left: 12,
                    child: _labelPill('OLDIN (Asl rasm)'),
                  ),
                  Positioned(
                    top: 12,
                    right: 12,
                    child: _labelPill('KEYIN (AI Dizayn)', highlight: true),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _labelPill(String text, {bool highlight = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: highlight
              ? AppColors.neonLime.withValues(alpha: 0.92)
              : Colors.black.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: highlight ? AppColors.ink : Colors.white,
          ),
        ),
      );
}

class _LeftSplitClipper extends CustomClipper<Rect> {
  _LeftSplitClipper(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fraction, size.height);

  @override
  bool shouldReclip(covariant _LeftSplitClipper oldClipper) =>
      oldClipper.fraction != fraction;
}

/// Reklama posteri yaratish va yuklab olish dialogi
class AdPosterBuilderDialog extends StatefulWidget {
  const AdPosterBuilderDialog({
    super.key,
    required this.repo,
    required this.design,
    required this.settings,
  });

  final StudioRepository repo;
  final StudioDesign design;
  final StudioSettings settings;

  @override
  State<AdPosterBuilderDialog> createState() => _AdPosterBuilderDialogState();
}

class _AdPosterBuilderDialogState extends State<AdPosterBuilderDialog> {
  final _posterKey = GlobalKey();
  late final _companyCtrl =
      TextEditingController(text: widget.settings.companyName);
  late final _phoneCtrl =
      TextEditingController(text: widget.settings.companyPhone);
  late final _productNameCtrl = TextEditingController(
    text: widget.design.placements.isNotEmpty
        ? widget.design.placements.map((e) => e.productName).join(' • ')
        : widget.design.title,
  );
  late final _productCodeCtrl = TextEditingController(
    text: widget.design.placements
        .map((e) => e.productCode ?? '')
        .where((e) => e.isNotEmpty)
        .join(', '),
  );
  late final _taglineCtrl =
      TextEditingController(text: 'Tabiiy tosh va zamonaviy interyer yechimi');
  bool _busy = false;
  bool _showPrice = false;

  @override
  void dispose() {
    _companyCtrl.dispose();
    _phoneCtrl.dispose();
    _productNameCtrl.dispose();
    _productCodeCtrl.dispose();
    _taglineCtrl.dispose();
    super.dispose();
  }

  Future<Uint8List?> _capturePosterPng() async {
    final boundary =
        _posterKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final image = await boundary.toImage(pixelRatio: 2.5);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _savePosterToStudio() async {
    setState(() => _busy = true);
    try {
      final png = await _capturePosterPng();
      if (png == null) throw Exception('Poster rasmga olinmadi');
      final url = await widget.repo.uploadImage(
        png,
        'poster_${widget.design.id}.png',
        folder: 'posters',
      );
      final updated =
          await widget.repo.updateDesign(widget.design.id, adPosterUrl: url);
      if (mounted) {
        showMessage(context, 'Reklama posteri saqlandi!');
        Navigator.pop(context, updated);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, 'Xatolik: $e', error: true);
      }
    }
  }

  Future<void> _downloadPoster() async {
    setState(() => _busy = true);
    try {
      final png = await _capturePosterPng();
      if (png == null) throw Exception('Poster rasmga olinmadi');
      final saveUri = await FilePicker.saveFile(
        dialogTitle: 'Reklama posterini saqlash',
        fileName: 'reklama_poster_${widget.design.id}.png',
        bytes: png,
      );
      if (saveUri != null) {
        if (mounted) showMessage(context, 'Poster saqlandi');
      }
    } catch (e) {
      if (mounted) showMessage(context, 'Xatolik: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final imgUrl = ApiClient.resolveUrl(
      widget.design.resultImageUrl?.isNotEmpty == true
          ? widget.design.resultImageUrl
          : widget.design.originalImageUrl,
    );

    return AlertDialog(
      backgroundColor: context.cardColor,
      title: const Row(
        children: [
          Icon(Icons.campaign_rounded, color: AppColors.neonLime),
          SizedBox(width: 8),
          Text('Reklama posteri yaratish'),
        ],
      ),
      content: SizedBox(
        width: 820,
        child: SingleChildScrollView(
          child: Wrap(
            spacing: 20,
            runSpacing: 20,
            children: [
              // Poster Preview
              SizedBox(
                width: 400,
                child: RepaintBoundary(
                  key: _posterKey,
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Top brand bar
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          color: const Color(0xFF111827),
                          child: Row(
                            children: [
                              Image.asset(
                                'assets/icons/receipt_logo_white.png',
                                width: 32,
                                height: 32,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.diamond_rounded,
                                  color: AppColors.neonLime,
                                  size: 28,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _companyCtrl.text.trim().isEmpty
                                      ? 'Namuna Tosh Jilo'
                                      : _companyCtrl.text.trim(),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 15,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: AppColors.neonLime,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  widget.design.roomType.toUpperCase(),
                                  style: const TextStyle(
                                    color: AppColors.ink,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 10,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Main room image
                        SizedBox(
                          height: 290,
                          width: double.infinity,
                          child: Image.network(
                            imgUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Center(
                              child: Icon(Icons.image_rounded,
                                  color: Colors.white54, size: 48),
                            ),
                          ),
                        ),
                        // Bottom info banner
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: [Color(0xFF111827), Color(0xFF1E293B)],
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _productNameCtrl.text.trim(),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                ),
                              ),
                              if (_productCodeCtrl.text.trim().isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'Kod: ${_productCodeCtrl.text.trim()}',
                                  style: const TextStyle(
                                    color: AppColors.neonLime,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 6),
                              Text(
                                _taglineCtrl.text.trim(),
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: AppColors.neonLime,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.phone_rounded,
                                            size: 14, color: AppColors.ink),
                                        const SizedBox(width: 6),
                                        Text(
                                          _phoneCtrl.text.trim(),
                                          style: const TextStyle(
                                            color: AppColors.ink,
                                            fontWeight: FontWeight.w900,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Spacer(),
                                  if (_showPrice &&
                                      widget.design.estimatedTotal > 0)
                                    Text(
                                      money(widget.design.estimatedTotal),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 14,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Controls
              SizedBox(
                width: 360,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _companyCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Kompaniya nomi',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _productNameCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Mahsulot nomi',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _productCodeCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Mahsulot kodi',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _phoneCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Telefon raqami',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _taglineCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Reklama matni',
                      ),
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Taxminiy narxni posterda ko‘rsatish',
                          style: TextStyle(fontSize: 13)),
                      value: _showPrice,
                      onChanged: (v) => setState(() => _showPrice = v == true),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Yopish'),
        ),
        OutlinedButton.icon(
          onPressed: _busy ? null : _downloadPoster,
          icon: const Icon(Icons.download_rounded, size: 18),
          label: const Text('Yuklab olish (PNG)'),
        ),
        FilledButton.icon(
          onPressed: _busy ? null : _savePosterToStudio,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.neonLime,
            foregroundColor: AppColors.ink,
          ),
          icon: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_rounded, size: 18),
          label: const Text('Galereyaga saqlash'),
        ),
      ],
    );
  }
}
