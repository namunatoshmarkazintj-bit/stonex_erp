import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../core/format.dart';
import '../../data/api_client.dart';
import '../../data/studio_repository.dart';
import '../../domain/studio_models.dart';
import '../common.dart';
import 'image_tools.dart';
import 'studio_widgets.dart';
import 'studio_theme.dart';

class StudioCatalogTab extends StatefulWidget {
  const StudioCatalogTab({
    super.key,
    required this.repo,
    required this.canEdit,
    required this.onUseInDesigner,
  });

  final StudioRepository repo;
  final bool canEdit;
  final void Function(StudioCatalogItem item) onUseInDesigner;

  @override
  State<StudioCatalogTab> createState() => _StudioCatalogTabState();
}

class _StudioCatalogTabState extends State<StudioCatalogTab> {
  List<StudioCatalogItem> _items = [];
  bool _loading = true;
  String _search = '';
  String _category = 'Barchasi';
  String _materialFilter = 'Barchasi';
  bool _onlyThreeViews = false;
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await widget.repo.catalog();
      if (mounted) {
        setState(() {
          _items = list;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showMessage(context, 'Katalog yuklanmadi: $e', error: true);
      }
    }
  }

  Future<void> _openEditModal(StudioCatalogItem item) async {
    final updated = await showDialog<StudioCatalogItem>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CatalogItemViewsDialog(repo: widget.repo, item: item),
    );
    if (updated != null && mounted) {
      setState(() {
        final idx =
            _items.indexWhere((e) => e.productId == updated.productId);
        if (idx >= 0) _items[idx] = updated;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cats = <String>{'Barchasi'};
    final mats = <String>{'Barchasi'};
    for (final i in _items) {
      if ((i.category ?? '').isNotEmpty) cats.add(i.category!);
      if ((i.materialType ?? '').isNotEmpty) mats.add(i.materialType!);
    }

    final q = _search.toLowerCase();
    final filtered = _items.where((i) {
      if (_category != 'Barchasi' && (i.category ?? '') != _category) {
        return false;
      }
      if (_materialFilter != 'Barchasi' &&
          (i.materialType ?? '') != _materialFilter) {
        return false;
      }
      if (_onlyThreeViews && !i.hasAllThreeViews) return false;
      if (q.isNotEmpty) {
        final hay =
            '${i.name} ${i.sku ?? ''} ${i.qrCode ?? ''} ${i.category ?? ''} ${i.color ?? ''} ${i.materialType ?? ''}'
                .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Filter bar
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.cardColor,
            borderRadius: BorderRadius.circular(2),
            border: Border.all(color: context.borderColor),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _search = v.trim()),
                  decoration: InputDecoration(
                    hintText: 'Qidirish (nomi, kodi, rangi...)',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    isDense: true,
                    suffixIcon: _search.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _search = '');
                            },
                          )
                        : null,
                  ),
                ),
              ),
              DropdownButton<String>(
                value: cats.contains(_category) ? _category : 'Barchasi',
                items: cats
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setState(() => _category = v ?? 'Barchasi'),
              ),
              DropdownButton<String>(
                value: mats.contains(_materialFilter)
                    ? _materialFilter
                    : 'Barchasi',
                items: mats
                    .map((m) => DropdownMenuItem(
                        value: m, child: Text('Material: $m')))
                    .toList(),
                onChanged: (v) =>
                    setState(() => _materialFilter = v ?? 'Barchasi'),
              ),
              FilterChip(
                label: const Text('3 tomonlama rasm bor'),
                selected: _onlyThreeViews,
                onSelected: (v) => setState(() => _onlyThreeViews = v),
              ),
              IconButton(
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded),
                tooltip: 'Yangilash',
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_loading)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (filtered.isEmpty)
          Expanded(
            child: Center(
              child: Text(
                'Mos mahsulotlar topilmadi',
                style: TextStyle(color: context.mutedColor),
              ),
            ),
          )
        else
          Expanded(
            child: GridView.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 340,
                mainAxisExtent: 370,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
              ),
              itemCount: filtered.length,
              itemBuilder: (_, idx) {
                final item = filtered[idx];
                return _CatalogCard(
                  item: item,
                  canEdit: widget.canEdit,
                  onEditViews: () => _openEditModal(item),
                  onUseInDesigner: () => widget.onUseInDesigner(item),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _CatalogCard extends StatelessWidget {
  const _CatalogCard({
    required this.item,
    required this.canEdit,
    required this.onEditViews,
    required this.onUseInDesigner,
  });

  final StudioCatalogItem item;
  final bool canEdit;
  final VoidCallback onEditViews;
  final VoidCallback onUseInDesigner;

  @override
  Widget build(BuildContext context) {
    final imgUrl = ApiClient.resolveUrl(item.primaryImage);
    return Container(
      decoration: BoxDecoration(
        color: context.cardColor,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: context.borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Image + 3-view badges
          InkWell(
            onTap: imgUrl.isNotEmpty
                ? () => showStudioImageZoom(context, imgUrl, title: item.name)
                : null,
            child: Stack(
              children: [
                SizedBox(
                  height: 150,
                  width: double.infinity,
                  child: imgUrl.isNotEmpty
                      ? Image.network(
                          imgUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => _emptyThumb(context),
                        )
                      : _emptyThumb(context),
                ),
                Positioned(
                  top: 8,
                  left: 8,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(2),
                    ),
                    child: Text(
                      item.category ?? 'Tovar',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 8,
                  right: 8,
                  child: Row(
                    children: [
                      _viewDot('F', item.frontImageUrl?.isNotEmpty == true),
                      const SizedBox(width: 4),
                      _viewDot('B', item.backImageUrl?.isNotEmpty == true),
                      const SizedBox(width: 4),
                      _viewDot('S', item.sideImageUrl?.isNotEmpty == true),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: context.inkColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Kod: ${item.sku ?? item.qrCode ?? '-'} • ${item.dimensions ?? item.unit}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: context.mutedColor),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if ((item.color ?? '').isNotEmpty)
                        _miniChip(context, item.color!),
                      if ((item.materialType ?? '').isNotEmpty)
                        _miniChip(context, item.materialType!),
                      _miniChip(
                        context,
                        'Ombor: ${qty(item.stock)} ${item.unit}',
                      ),
                    ],
                  ),
                  // Narx ko'rsatilmaydi: Studio — mijozlar ko'radigan vitrina
                  const Spacer(),
                  Row(
                    children: [
                      if (canEdit)
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: onEditViews,
                            icon: const Icon(Icons.view_in_ar_rounded, size: 15),
                            label: const Text('3D Rasmlar',
                                style: TextStyle(fontSize: 11.5)),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                            ),
                          ),
                        ),
                      if (canEdit) const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: onUseInDesigner,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                          icon: const Icon(Icons.auto_awesome_rounded, size: 15),
                          label: const Text('AI Dizayn',
                              style: TextStyle(
                                  fontSize: 11.5, fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyThumb(BuildContext context) => Container(
        color: context.stageColor,
        child: Icon(Icons.layers_rounded, size: 44, color: context.mutedColor),
      );

  Widget _viewDot(String label, bool ok) => Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: ok ? StudioColors.goldDeep : Colors.black54,
          borderRadius: BorderRadius.circular(2),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      );

  Widget _miniChip(BuildContext context, String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: context.stageColor,
          borderRadius: BorderRadius.circular(2),
        ),
        child: Text(
          text,
          style: TextStyle(fontSize: 10.5, color: context.mutedColor),
        ),
      );
}

/// 3 tomonlama (FRONT / BACK / SIDE VIEW) + qo'shimcha rasmlar yuklash dialogi
class _CatalogItemViewsDialog extends StatefulWidget {
  const _CatalogItemViewsDialog({required this.repo, required this.item});
  final StudioRepository repo;
  final StudioCatalogItem item;

  @override
  State<_CatalogItemViewsDialog> createState() =>
      _CatalogItemViewsDialogState();
}

class _CatalogItemViewsDialogState extends State<_CatalogItemViewsDialog> {
  late final _materialCtrl =
      TextEditingController(text: widget.item.materialType ?? '');
  late final _descCtrl =
      TextEditingController(text: widget.item.shortDescription ?? '');
  late String? _frontUrl = widget.item.frontImageUrl;
  late String? _backUrl = widget.item.backImageUrl;
  late String? _sideUrl = widget.item.sideImageUrl;
  late List<String> _extraUrls = List.from(widget.item.extraImages);
  bool _busy = false;
  String? _uploadingSlot;

  @override
  void dispose() {
    _materialCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAndUpload(String slot) async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Rasm tanlang (PNG, JPG, JPEG, WEBP)',
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
    );
    if (file == null) return;
    final bytes = await file.xFile.readAsBytes();
    if (bytes.isEmpty) return;

    setState(() => _uploadingSlot = slot);
    try {
      final url =
          await widget.repo.uploadImage(bytes, file.name, folder: 'products');
      if (!mounted) return;
      setState(() {
        if (slot == 'front') {
          _frontUrl = url;
        } else if (slot == 'back') {
          _backUrl = url;
        } else if (slot == 'side') {
          _sideUrl = url;
        } else {
          _extraUrls.add(url);
        }
        _uploadingSlot = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _uploadingSlot = null);
        showMessage(context, 'Rasm yuklanmadi: $e', error: true);
      }
    }
  }

  /// Ishlov berilgan rasmlarni qorong'i fonda ko'rsatadi; «Saqlash» bosilsa true.
  Future<bool> _preview(String title, List<(String, Uint8List)> images) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 760,
          child: Row(
            children: [
              for (final (label, bytes) in images)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Column(children: [
                      Text(label,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Container(
                        height: 300,
                        color: StudioColors.night,
                        padding: const EdgeInsets.all(12),
                        child: Image.memory(bytes, fit: BoxFit.contain),
                      ),
                    ]),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Bekor')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Saqlash')),
        ],
      ),
    );
    return ok == true;
  }

  /// Bitta rasmda old (chap) va orqa (o'ng) tomon: ikkiga bo'linadi, oq foni olib tashlanadi.
  Future<void> _splitFrontBack() async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Old va orqa tomoni yonma-yon turgan rasm',
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
    );
    if (file == null) return;
    final bytes = await file.xFile.readAsBytes();
    if (bytes.isEmpty || !mounted) return;
    setState(() => _uploadingSlot = 'split');
    try {
      final parts = await compute(splitFrontBackJob, bytes);
      if (!mounted) return;
      setState(() => _uploadingSlot = null);
      if (!await _preview('Old va orqa tomoni (oq fonsiz)',
          [('Old tomoni', parts[0]), ('Orqa tomoni', parts[1])])) {
        return;
      }
      setState(() => _uploadingSlot = 'split');
      final front = await widget.repo
          .uploadImage(parts[0], 'front.png', folder: 'products');
      final back =
          await widget.repo.uploadImage(parts[1], 'back.png', folder: 'products');
      if (!mounted) return;
      setState(() {
        _frontUrl = front;
        _backUrl = back;
        _uploadingSlot = null;
      });
      showMessage(context, 'Old va orqa tomoni qo‘yildi — «Saqlash» ni bosing');
    } catch (e) {
      if (mounted) {
        setState(() => _uploadingSlot = null);
        showMessage(context, 'Rasmga ishlov berib bo‘lmadi: $e', error: true);
      }
    }
  }

  /// Yuklangan rasmning oq fonini olib tashlaydi (faqat chetga tutashgan oq — mahsulotning oq joylari qoladi).
  Future<void> _removeBackground(String slot, String url) async {
    setState(() => _uploadingSlot = slot);
    try {
      final res = await http.get(Uri.parse(ApiClient.resolveUrl(url)));
      if (res.statusCode != 200) throw 'rasm yuklab olinmadi (${res.statusCode})';
      final out = await compute(removeWhiteBackgroundJob, res.bodyBytes);
      if (!mounted) return;
      setState(() => _uploadingSlot = null);
      if (!await _preview('Oq fonsiz ko‘rinish', [('Natija', out)])) return;
      setState(() => _uploadingSlot = slot);
      final newUrl =
          await widget.repo.uploadImage(out, '$slot.png', folder: 'products');
      if (!mounted) return;
      setState(() {
        if (slot == 'front') {
          _frontUrl = newUrl;
        } else if (slot == 'back') {
          _backUrl = newUrl;
        } else if (slot == 'side') {
          _sideUrl = newUrl;
        }
        _uploadingSlot = null;
      });
      showMessage(context, 'Oq fon olib tashlandi — «Saqlash» ni bosing');
    } catch (e) {
      if (mounted) {
        setState(() => _uploadingSlot = null);
        showMessage(context, 'Fonni olib tashlab bo‘lmadi: $e', error: true);
      }
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final updated = await widget.repo.updateCatalogMeta(
        widget.item.productId,
        materialType: _materialCtrl.text.trim(),
        shortDescription: _descCtrl.text.trim(),
        frontImageUrl: _frontUrl,
        backImageUrl: _backUrl,
        sideImageUrl: _sideUrl,
        extraImages: _extraUrls,
      );
      if (mounted) {
        showMessage(context, 'Mahsulot katalogi saqlandi');
        Navigator.pop(context, updated);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, 'Saqlashda xatolik: $e', error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: context.cardColor,
      title: Text('${widget.item.name} — 3 tomonlama ko‘rinish'),
      content: SizedBox(
        width: 720,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: _uploadingSlot != null ? null : _splitFrontBack,
                  icon: _uploadingSlot == 'split'
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.call_split_rounded, size: 16),
                  label: const Text(
                      'Old va orqa bitta rasmda (ikkiga bo‘lish, oq fonsiz)'),
                ),
              ),
              const SizedBox(height: 10),
              // 3 ta asosiy ko'rinish kataklari
              Row(
                children: [
                  Expanded(
                    child: _viewUploadBox(
                      title: '1. FRONT VIEW',
                      subtitle: 'Old tomoni',
                      url: _frontUrl,
                      slot: 'front',
                      onDelete: () => setState(() => _frontUrl = null),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _viewUploadBox(
                      title: '2. BACK VIEW',
                      subtitle: 'Orqa tomoni',
                      url: _backUrl,
                      slot: 'back',
                      onDelete: () => setState(() => _backUrl = null),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _viewUploadBox(
                      title: '3. SIDE VIEW',
                      subtitle: 'Yon tomoni',
                      url: _sideUrl,
                      slot: 'side',
                      onDelete: () => setState(() => _sideUrl = null),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Text(
                    'Qo‘shimcha rasmlar (${_extraUrls.length})',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: context.inkColor,
                    ),
                  ),
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: _uploadingSlot != null
                        ? null
                        : () => _pickAndUpload('extra'),
                    icon: const Icon(Icons.add_photo_alternate_rounded, size: 16),
                    label: const Text('Qo‘shimcha rasm'),
                  ),
                ],
              ),
              if (_extraUrls.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (int i = 0; i < _extraUrls.length; i++)
                      Stack(
                        children: [
                          InkWell(
                            onTap: () => showStudioImageZoom(
                                context, _extraUrls[i],
                                title: widget.item.name),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: Image.network(
                                ApiClient.resolveUrl(_extraUrls[i]),
                                width: 84,
                                height: 84,
                                fit: BoxFit.cover,
                              ),
                            ),
                          ),
                          Positioned(
                            top: 2,
                            right: 2,
                            child: InkWell(
                              onTap: () =>
                                  setState(() => _extraUrls.removeAt(i)),
                              child: Container(
                                padding: const EdgeInsets.all(2),
                                decoration: const BoxDecoration(
                                  color: Colors.black54,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.close,
                                    color: Colors.white, size: 14),
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                controller: _materialCtrl,
                decoration: const InputDecoration(
                  labelText: 'Material turi (Marmar, Keramogranit, Kafel...)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Qisqacha tavsifi (AI prompt uchun ham foydali)',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Bekor'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Saqlash'),
        ),
      ],
    );
  }

  Widget _viewUploadBox({
    required String title,
    required String subtitle,
    required String? url,
    required String slot,
    required VoidCallback onDelete,
  }) {
    final resolved = ApiClient.resolveUrl(url);
    final isUploading = _uploadingSlot == slot;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.stageColor,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(
          color: resolved.isNotEmpty
              ? context.goldInk
              : context.borderColor,
        ),
      ),
      child: Column(
        children: [
          Text(title,
              style:
                  const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
          Text(subtitle,
              style: TextStyle(fontSize: 11, color: context.mutedColor)),
          const SizedBox(height: 8),
          InkWell(
            onTap: resolved.isNotEmpty
                ? () => showStudioImageZoom(context, resolved, title: title)
                : () => _pickAndUpload(slot),
            child: Container(
              height: 120,
              width: double.infinity,
              decoration: BoxDecoration(
                color: context.stageColor,
                borderRadius: BorderRadius.circular(2),
              ),
              clipBehavior: Clip.antiAlias,
              child: isUploading
                  ? const Center(child: CircularProgressIndicator())
                  : resolved.isNotEmpty
                      ? Image.network(resolved, fit: BoxFit.cover)
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.cloud_upload_outlined,
                                size: 30, color: context.mutedColor),
                            const SizedBox(height: 4),
                            Text('Yuklash',
                                style: TextStyle(
                                    fontSize: 11, color: context.mutedColor)),
                          ],
                        ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton.icon(
                onPressed: isUploading ? null : () => _pickAndUpload(slot),
                icon: const Icon(Icons.upload_rounded, size: 15),
                label: Text(resolved.isNotEmpty ? 'Almashtirish' : 'Tanlash',
                    style: const TextStyle(fontSize: 11.5)),
              ),
              if (resolved.isNotEmpty)
                IconButton(
                  onPressed: isUploading || _uploadingSlot != null
                      ? null
                      : () => _removeBackground(slot, url!),
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                  tooltip: 'Oq fonni olib tashlash',
                ),
              if (resolved.isNotEmpty)
                IconButton(
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline_rounded,
                      color: AppColors.danger, size: 17),
                  tooltip: 'O‘chirish',
                ),
            ],
          ),
        ],
      ),
    );
  }
}
