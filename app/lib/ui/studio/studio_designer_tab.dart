import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/api_client.dart';
import '../../data/repositories.dart';
import '../../data/studio_repository.dart';
import '../../domain/models.dart';
import '../../domain/studio_models.dart';
import '../common.dart';
import 'studio_widgets.dart';

class StudioDesignerTab extends StatefulWidget {
  const StudioDesignerTab({
    super.key,
    required this.repo,
    this.initialProduct,
    required this.onDesignSaved,
  });

  final StudioRepository repo;
  final StudioCatalogItem? initialProduct;
  final VoidCallback onDesignSaved;

  @override
  State<StudioDesignerTab> createState() => _StudioDesignerTabState();
}

class _DraftPlacement {
  _DraftPlacement({
    required this.item,
    required this.zone,
    this.areaM2 = 10,
    this.extraService = 0,
  });

  StudioCatalogItem item;
  String zone;
  double areaM2;
  double extraService;

  double get subtotal => (item.price * areaM2) + extraService;

  StudioPlacement toPlacement() => StudioPlacement(
        productId: item.productId,
        productName: item.name,
        productCode: item.sku ?? item.qrCode,
        materialType: item.materialType,
        color: item.color,
        zone: zone,
        unit: item.unit,
        unitPrice: item.price,
        areaM2: areaM2,
        quantity: areaM2,
        extraServiceCost: extraService,
        subtotal: subtotal,
        referenceImageUrl: item.primaryImage,
      );
}

class _StudioDesignerTabState extends State<StudioDesignerTab> {
  String _roomType = 'Mehmonxona';
  String? _roomImageUrl;
  bool _uploadingRoom = false;
  bool _generating = false;

  final _titleCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  Customer? _selectedCustomer;
  List<Customer> _customers = [];
  List<StudioCatalogItem> _catalog = [];
  final List<_DraftPlacement> _placements = [];
  StudioDesign? _generatedDesign;

  @override
  void initState() {
    super.initState();
    if (widget.initialProduct != null) {
      _placements.add(_DraftPlacement(
        item: widget.initialProduct!,
        zone: 'Polga',
      ));
    }
    _loadInitialData();
  }

  @override
  void didUpdateWidget(covariant StudioDesignerTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialProduct != null &&
        widget.initialProduct?.productId != oldWidget.initialProduct?.productId) {
      final exists =
          _placements.any((p) => p.item.productId == widget.initialProduct!.productId);
      if (!exists) {
        setState(() {
          _placements.add(_DraftPlacement(
            item: widget.initialProduct!,
            zone: 'Polga',
          ));
        });
      }
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    try {
      final catFuture = widget.repo.catalog();
      final custFuture = context.read<AppRepositories>().customers.listCustomers();
      final results = await Future.wait([catFuture, custFuture]);
      if (mounted) {
        setState(() {
          _catalog = results[0] as List<StudioCatalogItem>;
          _customers = results[1] as List<Customer>;
        });
      }
    } catch (_) {}
  }

  Future<void> _pickRoomImage() async {
    final f = await FilePicker.pickFile(
      dialogTitle: 'Xona rasmini tanlang (PNG, JPG, JPEG, WEBP)',
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
    );
    if (f == null) return;
    final bytes = await f.xFile.readAsBytes();
    if (bytes.isEmpty) return;

    setState(() => _uploadingRoom = true);
    try {
      final url =
          await widget.repo.uploadImage(bytes, f.name, folder: 'rooms');
      if (mounted) {
        setState(() {
          _roomImageUrl = url;
          _uploadingRoom = false;
          _generatedDesign = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _uploadingRoom = false);
        showMessage(context, 'Xona rasmi yuklanmadi: $e', error: true);
      }
    }
  }

  Future<void> _pickProduct({int? replaceIndex}) async {
    if (_catalog.isEmpty) {
      await _loadInitialData();
    }
    if (!mounted) return;
    final picked = await showDialog<StudioCatalogItem>(
      context: context,
      builder: (_) => _StudioProductPickerDialog(catalog: _catalog),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (replaceIndex != null) {
        _placements[replaceIndex].item = picked;
      } else {
        _placements.add(_DraftPlacement(item: picked, zone: 'Polga'));
      }
    });
  }

  Future<void> _generate({bool regenerate = false}) async {
    if (_roomImageUrl == null || _roomImageUrl!.isEmpty) {
      showMessage(context, 'Avval xona yoki uy rasmini yuklang', error: true);
      return;
    }
    if (_placements.isEmpty) {
      showMessage(context, 'Kamida 1 ta mahsulot tanlang', error: true);
      return;
    }

    setState(() => _generating = true);
    try {
      final StudioDesign design;
      if (regenerate && _generatedDesign != null) {
        design = await widget.repo.regenerateDesign(_generatedDesign!.id);
      } else {
        design = await widget.repo.generateDesign(
          title: _titleCtrl.text.trim().isEmpty ? null : _titleCtrl.text.trim(),
          roomType: _roomType,
          originalImageUrl: _roomImageUrl!,
          placements: _placements.map((p) => p.toPlacement()).toList(),
          customerId: _selectedCustomer?.id,
          customerName: _selectedCustomer?.name,
          customerPhone: _selectedCustomer?.phone,
          notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        );
      }
      if (mounted) {
        setState(() {
          _generatedDesign = design;
          _generating = false;
        });
        widget.onDesignSaved();
        if (design.aiStatus == 'completed') {
          showMessage(context, 'AI interyer dizayni yaratildi va saqlandi!');
        } else {
          showMessage(
            context,
            design.aiMessage ?? 'Dizayn saqlandi (Demo rejim)',
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _generating = false);
        showMessage(context, 'AI generatsiya xatosi: $e', error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalEstimate =
        _placements.fold<double>(0, (sum, p) => sum + p.subtotal);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth > 950;
              final left = _buildRoomAndProductsPanel(context, totalEstimate);
              final right = _buildResultPanel(context);
              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: left),
                    const SizedBox(width: 16),
                    Expanded(flex: 6, child: right),
                  ],
                );
              }
              return Column(
                children: [
                  left,
                  const SizedBox(height: 16),
                  right,
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildRoomAndProductsPanel(
      BuildContext context, double totalEstimate) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '1. Xona rasmi va joy turi',
            style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 15,
                color: context.inkColor),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final rt in studioRoomTypes)
                ChoiceChip(
                  label: Text(rt, style: const TextStyle(fontSize: 12)),
                  selected: _roomType == rt,
                  onSelected: (_) => setState(() => _roomType = rt),
                ),
            ],
          ),
          const SizedBox(height: 12),
          // Large Upload Area
          InkWell(
            onTap: _uploadingRoom ? null : _pickRoomImage,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              height: 200,
              width: double.infinity,
              decoration: BoxDecoration(
                color: context.isDark
                    ? const Color(0xFF161B22)
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _roomImageUrl != null
                      ? const Color(0xFF10B981)
                      : context.borderColor,
                  width: 1.5,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: _uploadingRoom
                  ? const Center(child: CircularProgressIndicator())
                  : _roomImageUrl != null
                      ? Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.network(
                              ApiClient.resolveUrl(_roomImageUrl!),
                              fit: BoxFit.cover,
                            ),
                            Positioned(
                              bottom: 8,
                              right: 8,
                              child: FilledButton.icon(
                                onPressed: _pickRoomImage,
                                icon: const Icon(Icons.swap_horiz_rounded,
                                    size: 16),
                                label: const Text('Almashtirish'),
                              ),
                            ),
                          ],
                        )
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add_photo_alternate_outlined,
                                size: 44, color: context.mutedColor),
                            const SizedBox(height: 8),
                            Text(
                              'Uy yoki xona rasmini yuklang',
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: context.inkColor),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'PNG, JPG, JPEG, WEBP (max 10 MB)',
                              style: TextStyle(
                                  fontSize: 11.5, color: context.mutedColor),
                            ),
                          ],
                        ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  '2. Mahsulotlar va joylashuv (${_placements.length})',
                  style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                      color: context.inkColor),
                ),
              ),
              FilledButton.icon(
                onPressed: () => _pickProduct(),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.neonLime,
                  foregroundColor: AppColors.ink,
                ),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Mahsulot qo‘shish',
                    style:
                        TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_placements.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: context.isDark
                    ? const Color(0xFF161B22)
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                'Masalan: Polga oq marmar, Devorga kulrang marmar, Dekorga qora tosh tanlang.',
                style: TextStyle(fontSize: 12.5, color: context.mutedColor),
              ),
            )
          else
            Column(
              children: [
                for (int i = 0; i < _placements.length; i++)
                  _buildPlacementCard(context, i),
              ],
            ),
          const SizedBox(height: 14),
          // Hisob-kitob
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: const Color(0xFF10B981).withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                const Icon(Icons.calculate_rounded,
                    color: Color(0xFF10B981), size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Taxminiy hisob-kitob (kiritilgan m²/miqdor bo‘yicha)',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                      Text(
                        money(totalEstimate),
                        style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF10B981)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _titleCtrl,
            decoration: const InputDecoration(
              labelText: 'Dizayn nomi (ixtiyoriy)',
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<Customer?>(
            value: _selectedCustomer,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Mijozga biriktirish (ixtiyoriy)',
              isDense: true,
            ),
            items: [
              const DropdownMenuItem<Customer?>(
                  value: null, child: Text('Mijoz tanlanmagan')),
              ..._customers.map((c) => DropdownMenuItem<Customer?>(
                    value: c,
                    child: Text('${c.name} (${c.phone ?? ''})'),
                  )),
            ],
            onChanged: (v) => setState(() => _selectedCustomer = v),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _notesCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Qo‘shimcha izoh / dizayner ko‘rsatmasi',
              isDense: true,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _generating ? null : () => _generate(),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.neonLime,
                foregroundColor: AppColors.ink,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              icon: _generating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_awesome_rounded),
              label: Text(
                _generating
                    ? 'AI dizayn yaratmoqda...'
                    : 'AI Interyer Dizayn Yaratish',
                style:
                    const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlacementCard(BuildContext context, int index) {
    final p = _placements[index];
    final imgUrl = ApiClient.resolveUrl(p.item.primaryImage);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.isDark
            ? const Color(0xFF161B22)
            : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: imgUrl.isNotEmpty
                    ? Image.network(imgUrl,
                        width: 44, height: 44, fit: BoxFit.cover)
                    : Container(
                        width: 44,
                        height: 44,
                        color: context.borderColor,
                        child: const Icon(Icons.layers_rounded, size: 20),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.item.name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 13)),
                    Text(
                      '${money(p.item.price)} / ${p.item.unit} • Jami: ${money(p.subtotal)}',
                      style: TextStyle(fontSize: 11.5, color: context.mutedColor),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => _pickProduct(replaceIndex: index),
                icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                tooltip: 'Mahsulotni almashtirish',
              ),
              IconButton(
                onPressed: () => setState(() => _placements.removeAt(index)),
                icon: const Icon(Icons.delete_outline_rounded,
                    size: 18, color: AppColors.danger),
                tooltip: 'Olib tashlash',
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: DropdownButtonFormField<String>(
                  value: p.zone,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Joylashuv sohasi',
                    isDense: true,
                  ),
                  items: studioPlacementZones
                      .map((z) => DropdownMenuItem(value: z, child: Text(z)))
                      .toList(),
                  onChanged: (v) => setState(() => p.zone = v ?? 'Polga'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: TextFormField(
                  initialValue: qty(p.areaM2),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Miqdor (${p.item.unit})',
                    isDense: true,
                  ),
                  onChanged: (v) =>
                      setState(() => p.areaM2 = parseInput(v) ?? 0),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: TextFormField(
                  initialValue: qty(p.extraService),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Qo‘sh. xizmat',
                    isDense: true,
                  ),
                  onChanged: (v) =>
                      setState(() => p.extraService = parseInput(v) ?? 0),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildResultPanel(BuildContext context) {
    final d = _generatedDesign;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Before / After Natija',
                style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                    color: context.inkColor),
              ),
              const Spacer(),
              if (d != null && d.resultImageUrl != null) ...[
                OutlinedButton.icon(
                  onPressed: _generating ? null : () => _generate(regenerate: true),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Qayta generatsiya'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () => saveImageUrlToDisk(
                    context,
                    d.resultImageUrl!,
                    'ai_dizayn_${d.id}.png',
                  ),
                  icon: const Icon(Icons.download_rounded, size: 16),
                  label: const Text('Yuklab olish'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          if (_generating)
            Container(
              height: 360,
              alignment: Alignment.center,
              child: const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 14),
                  Text('AI xona arxitekturasini saqlagan holda dizayn yaratmoqda...'),
                ],
              ),
            )
          else if (d == null)
            Container(
              height: 360,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: context.isDark
                    ? const Color(0xFF161B22)
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.compare_rounded,
                      size: 52, color: context.mutedColor),
                  const SizedBox(height: 10),
                  Text(
                    'Xona rasmi va mahsulotlarni tanlab, «AI Interyer Dizayn Yaratish» ni bosing',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.mutedColor),
                  ),
                ],
              ),
            )
          else ...[
            if (d.aiStatus != 'completed')
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline_rounded,
                        color: Color(0xFFD97706)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        d.aiMessage ??
                            'AI API sozlanmagan (Demo rejim). Soxta AI natijasi ko‘rsatilmaydi.',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
            if (d.resultImageUrl != null && d.resultImageUrl!.isNotEmpty) ...[
              BeforeAfterSlider(
                beforeUrl: d.originalImageUrl,
                afterUrl: d.resultImageUrl!,
                height: 380,
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () => showStudioImageZoom(
                        context, d.originalImageUrl,
                        title: 'OLDIN — Asl rasm'),
                    icon: const Icon(Icons.zoom_in_rounded, size: 16),
                    label: const Text('Asl rasmni kattalashtirish'),
                  ),
                  TextButton.icon(
                    onPressed: () => showStudioImageZoom(
                        context, d.resultImageUrl!,
                        title: 'KEYIN — AI Dizayn'),
                    icon: const Icon(Icons.zoom_in_rounded, size: 16),
                    label: const Text('Natijani kattalashtirish'),
                  ),
                ],
              ),
            ] else
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.network(
                  ApiClient.resolveUrl(d.originalImageUrl),
                  height: 300,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),
            if ((d.promptUsed ?? '').isNotEmpty) ...[
              const SizedBox(height: 12),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('AI Prompt (avtomatik shakllantirilgan)',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: context.isDark
                          ? const Color(0xFF161B22)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: SelectableText(
                      d.promptUsed!,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _StudioProductPickerDialog extends StatefulWidget {
  const _StudioProductPickerDialog({required this.catalog});
  final List<StudioCatalogItem> catalog;

  @override
  State<_StudioProductPickerDialog> createState() =>
      _StudioProductPickerDialogState();
}

class _StudioProductPickerDialogState
    extends State<_StudioProductPickerDialog> {
  String _q = '';
  String _cat = 'Barchasi';
  String _mat = 'Barchasi';

  @override
  Widget build(BuildContext context) {
    final cats = <String>{'Barchasi'};
    final mats = <String>{'Barchasi'};
    for (final c in widget.catalog) {
      if ((c.category ?? '').isNotEmpty) cats.add(c.category!);
      if ((c.materialType ?? '').isNotEmpty) mats.add(c.materialType!);
    }

    final q = _q.toLowerCase();
    final list = widget.catalog.where((i) {
      if (_cat != 'Barchasi' && i.category != _cat) return false;
      if (_mat != 'Barchasi' && i.materialType != _mat) return false;
      if (q.isNotEmpty) {
        final hay =
            '${i.name} ${i.sku ?? ''} ${i.color ?? ''} ${i.dimensions ?? ''} ${i.materialType ?? ''}'
                .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    return AlertDialog(
      backgroundColor: context.cardColor,
      title: const Text('ERP Katalogidan mahsulot tanlash'),
      content: SizedBox(
        width: 680,
        height: 480,
        child: Column(
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: 240,
                  child: TextField(
                    onChanged: (v) => setState(() => _q = v.trim()),
                    decoration: const InputDecoration(
                      hintText: 'Nomi, kodi, o‘lchami, rangi...',
                      prefixIcon: Icon(Icons.search_rounded, size: 18),
                      isDense: true,
                    ),
                  ),
                ),
                DropdownButton<String>(
                  value: cats.contains(_cat) ? _cat : 'Barchasi',
                  items: cats
                      .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                      .toList(),
                  onChanged: (v) => setState(() => _cat = v ?? 'Barchasi'),
                ),
                DropdownButton<String>(
                  value: mats.contains(_mat) ? _mat : 'Barchasi',
                  items: mats
                      .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                      .toList(),
                  onChanged: (v) => setState(() => _mat = v ?? 'Barchasi'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, idx) {
                  final item = list[idx];
                  final img = ApiClient.resolveUrl(item.primaryImage);
                  return ListTile(
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: img.isNotEmpty
                          ? Image.network(img,
                              width: 44, height: 44, fit: BoxFit.cover)
                          : Container(
                              width: 44,
                              height: 44,
                              color: context.borderColor,
                              child: const Icon(Icons.layers_rounded),
                            ),
                    ),
                    title: Text(item.name,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(
                      '${item.category ?? '-'} • ${item.dimensions ?? '-'} • ${item.color ?? '-'} • ${money(item.price)}/${item.unit}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    onTap: () => Navigator.pop(context, item),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Yopish')),
      ],
    );
  }
}
