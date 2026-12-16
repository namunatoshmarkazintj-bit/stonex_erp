import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/api_client.dart';
import '../../data/studio_repository.dart';
import '../../domain/studio_models.dart';
import '../common.dart';
import 'studio_widgets.dart';

class StudioFinishedTab extends StatefulWidget {
  const StudioFinishedTab({
    super.key,
    required this.repo,
    required this.canEdit,
  });

  final StudioRepository repo;
  final bool canEdit;

  @override
  State<StudioFinishedTab> createState() => _StudioFinishedTabState();
}

class _StudioFinishedTabState extends State<StudioFinishedTab> {
  List<StudioFinishedProduct> _items = [];
  bool _loading = true;
  String _selectedCat = 'Barchasi';
  String _search = '';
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
      final list = await widget.repo.finishedProducts();
      if (mounted) {
        setState(() {
          _items = list;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showMessage(context, 'Yuklashda xatolik: $e', error: true);
      }
    }
  }

  Future<void> _openForm([StudioFinishedProduct? existing]) async {
    final saved = await showDialog<StudioFinishedProduct>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _FinishedFormDialog(
        repo: widget.repo,
        existing: existing,
      ),
    );
    if (saved != null) _load();
  }

  Future<void> _deleteItem(StudioFinishedProduct item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tayyor mahsulotni o‘chirish'),
        content: Text('"${item.name}" o‘chirilsinmi?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Bekor')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text('O‘chirish'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.repo.deleteFinishedProduct(item.id);
      _load();
    } catch (e) {
      if (mounted) showMessage(context, 'Xatolik: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.toLowerCase();
    final filtered = _items.where((i) {
      if (_selectedCat != 'Barchasi' && i.category != _selectedCat) return false;
      if (q.isNotEmpty) {
        final hay =
            '${i.name} ${i.category} ${i.materialUsed ?? ''} ${i.description ?? ''}'
                .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.cardColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 280,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => setState(() => _search = v.trim()),
                      decoration: const InputDecoration(
                        hintText: 'Tayyor mahsulot qidirish...',
                        prefixIcon: Icon(Icons.search_rounded, size: 18),
                        isDense: true,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (widget.canEdit)
                    FilledButton.icon(
                      onPressed: () => _openForm(),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.neonLime,
                        foregroundColor: AppColors.ink,
                      ),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Yangi tayyor mahsulot',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final cat in ['Barchasi', ...studioFinishedCategories])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(cat),
                          selected: _selectedCat == cat,
                          onSelected: (_) => setState(() => _selectedCat = cat),
                        ),
                      ),
                  ],
                ),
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
                'Ushbu kategoriyada tayyor mahsulotlar hozircha yo‘q',
                style: TextStyle(color: context.mutedColor),
              ),
            ),
          )
        else
          Expanded(
            child: GridView.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 350,
                mainAxisExtent: 340,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
              ),
              itemCount: filtered.length,
              itemBuilder: (_, idx) {
                final item = filtered[idx];
                final imgUrl = item.images.isNotEmpty
                    ? ApiClient.resolveUrl(item.images.first)
                    : '';
                return Container(
                  decoration: BoxDecoration(
                    color: context.cardColor,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: context.borderColor),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InkWell(
                        onTap: imgUrl.isNotEmpty
                            ? () => showStudioImageZoom(context, imgUrl,
                                title: item.name)
                            : null,
                        child: Stack(
                          children: [
                            SizedBox(
                              height: 150,
                              width: double.infinity,
                              child: imgUrl.isNotEmpty
                                  ? Image.network(imgUrl, fit: BoxFit.cover)
                                  : Container(
                                      color: context.isDark
                                          ? const Color(0xFF1E232B)
                                          : const Color(0xFFF1F5F9),
                                      child: Icon(Icons.architecture_rounded,
                                          size: 44, color: context.mutedColor),
                                    ),
                            ),
                            Positioned(
                              top: 8,
                              left: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.7),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  item.category,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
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
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                  color: context.inkColor,
                                ),
                              ),
                              if ((item.materialUsed ?? '').isNotEmpty)
                                Text(
                                  'Material: ${item.materialUsed}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      color: context.mutedColor),
                                ),
                              if ((item.description ?? '').isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  item.description!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      color: context.mutedColor),
                                ),
                              ],
                              const Spacer(),
                              Row(
                                children: [
                                  Text(
                                    '${money(item.price)} / ${item.pricingMethod}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 14,
                                      color: Color(0xFF10B981),
                                    ),
                                  ),
                                  const Spacer(),
                                  if (widget.canEdit) ...[
                                    IconButton(
                                      onPressed: () => _openForm(item),
                                      icon: const Icon(Icons.edit_rounded,
                                          size: 18),
                                      tooltip: 'Tahrirlash',
                                    ),
                                    IconButton(
                                      onPressed: () => _deleteItem(item),
                                      icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          size: 18,
                                          color: AppColors.danger),
                                      tooltip: 'O‘chirish',
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _FinishedFormDialog extends StatefulWidget {
  const _FinishedFormDialog({required this.repo, this.existing});
  final StudioRepository repo;
  final StudioFinishedProduct? existing;

  @override
  State<_FinishedFormDialog> createState() => _FinishedFormDialogState();
}

class _FinishedFormDialogState extends State<_FinishedFormDialog> {
  late final _nameCtrl = TextEditingController(text: widget.existing?.name);
  late String _category =
      widget.existing?.category ?? studioFinishedCategories.first;
  late final _materialCtrl =
      TextEditingController(text: widget.existing?.materialUsed);
  late final _priceCtrl = TextEditingController(
      text: widget.existing != null ? qty(widget.existing!.price) : '');
  late String _pricingMethod = widget.existing?.pricingMethod ?? 'm2';
  late final _descCtrl =
      TextEditingController(text: widget.existing?.description);
  late final _prodInfoCtrl =
      TextEditingController(text: widget.existing?.productionInfo);
  late List<String> _images = List.from(widget.existing?.images ?? const []);
  bool _busy = false;
  bool _uploading = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _materialCtrl.dispose();
    _priceCtrl.dispose();
    _descCtrl.dispose();
    _prodInfoCtrl.dispose();
    super.dispose();
  }

  Future<void> _uploadImage() async {
    final f = await FilePicker.pickFile(
      dialogTitle: 'Rasm tanlang (PNG, JPG, JPEG, WEBP)',
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
    );
    if (f == null) return;
    final bytes = await f.xFile.readAsBytes();
    if (bytes.isEmpty) return;
    setState(() => _uploading = true);
    try {
      final url =
          await widget.repo.uploadImage(bytes, f.name, folder: 'finished');
      if (mounted) {
        setState(() {
          _images.add(url);
          _uploading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _uploading = false);
        showMessage(context, 'Rasm yuklanmadi: $e', error: true);
      }
    }
  }

  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty) {
      showMessage(context, 'Nomini kiriting', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final price = parseInput(_priceCtrl.text) ?? 0;
      final saved = widget.existing == null
          ? await widget.repo.createFinishedProduct(
              name: _nameCtrl.text.trim(),
              category: _category,
              materialUsed: _materialCtrl.text.trim(),
              images: _images,
              description: _descCtrl.text.trim(),
              price: price,
              pricingMethod: _pricingMethod,
              productionInfo: _prodInfoCtrl.text.trim(),
            )
          : await widget.repo.updateFinishedProduct(
              widget.existing!.id,
              name: _nameCtrl.text.trim(),
              category: _category,
              materialUsed: _materialCtrl.text.trim(),
              images: _images,
              description: _descCtrl.text.trim(),
              price: price,
              pricingMethod: _pricingMethod,
              productionInfo: _prodInfoCtrl.text.trim(),
            );
      if (mounted) Navigator.pop(context, saved);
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
      title: Text(widget.existing == null
          ? 'Yangi tayyor mahsulot'
          : 'Tayyor mahsulotni tahrirlash'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(labelText: 'Mahsulot nomi *'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: _category,
                decoration: const InputDecoration(labelText: 'Kategoriya'),
                items: studioFinishedCategories
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) =>
                    setState(() => _category = v ?? studioFinishedCategories.first),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _materialCtrl,
                decoration:
                    const InputDecoration(labelText: 'Ishlatilgan material'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _priceCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration:
                          const InputDecoration(labelText: 'Narxi (so‘m)'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _pricingMethod,
                      decoration:
                          const InputDecoration(labelText: 'Hisoblash usuli'),
                      items: const [
                        DropdownMenuItem(value: 'm2', child: Text('m²')),
                        DropdownMenuItem(value: 'metr', child: Text('metr')),
                        DropdownMenuItem(value: 'dona', child: Text('dona')),
                        DropdownMenuItem(
                            value: 'kelishilgan', child: Text('Kelishilgan')),
                      ],
                      onChanged: (v) =>
                          setState(() => _pricingMethod = v ?? 'm2'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descCtrl,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Tavsif'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _prodInfoCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                    labelText: 'Ishlab chiqarish haqida ma’lumot'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text('Rasmlar (${_images.length})',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: _uploading ? null : _uploadImage,
                    icon: const Icon(Icons.add_photo_alternate_rounded, size: 16),
                    label: Text(_uploading ? 'Yuklanmoqda...' : 'Rasm yuklash'),
                  ),
                ],
              ),
              if (_images.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (int i = 0; i < _images.length; i++)
                      Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.network(
                              ApiClient.resolveUrl(_images[i]),
                              width: 76,
                              height: 76,
                              fit: BoxFit.cover,
                            ),
                          ),
                          Positioned(
                            top: 2,
                            right: 2,
                            child: InkWell(
                              onTap: () => setState(() => _images.removeAt(i)),
                              child: Container(
                                padding: const EdgeInsets.all(2),
                                decoration: const BoxDecoration(
                                  color: Colors.black54,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.close,
                                    color: Colors.white, size: 13),
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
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
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.neonLime,
            foregroundColor: AppColors.ink,
          ),
          child: const Text('Saqlash'),
        ),
      ],
    );
  }
}
