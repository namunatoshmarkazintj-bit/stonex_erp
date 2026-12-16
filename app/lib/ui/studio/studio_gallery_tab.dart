import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/api_client.dart';
import '../../data/studio_repository.dart';
import '../../domain/studio_models.dart';
import '../common.dart';
import 'studio_widgets.dart';

class StudioGalleryTab extends StatefulWidget {
  const StudioGalleryTab({
    super.key,
    required this.repo,
    required this.canEdit,
    required this.canDelete,
  });

  final StudioRepository repo;
  final bool canEdit;
  final bool canDelete;

  @override
  State<StudioGalleryTab> createState() => _StudioGalleryTabState();
}

class _StudioGalleryTabState extends State<StudioGalleryTab> {
  List<StudioDesign> _designs = [];
  StudioSettings? _settings;
  bool _loading = true;
  String _search = '';
  String _roomFilter = 'Barchasi';
  bool _onlyPosters = false;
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
      final res = await Future.wait([
        widget.repo.designs(),
        widget.repo.settings(),
      ]);
      if (mounted) {
        setState(() {
          _designs = res[0] as List<StudioDesign>;
          _settings = res[1] as StudioSettings;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showMessage(context, 'Galereya yuklanmadi: $e', error: true);
      }
    }
  }

  Future<void> _openPosterBuilder(StudioDesign d) async {
    final s = _settings ??
        const StudioSettings(
          aiConfigured: false,
          aiProvider: 'gemini',
          aiModel: 'gemini-2.5-flash-image',
          companyPhone: '+998 90 000 00 00',
          companyName: 'Namuna Tosh Jilo',
        );
    final updated = await showDialog<StudioDesign>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          AdPosterBuilderDialog(repo: widget.repo, design: d, settings: s),
    );
    if (updated != null && mounted) _load();
  }

  void _openBeforeAfter(StudioDesign d) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.cardColor,
        title: Text(d.title),
        content: SizedBox(
          width: 760,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (d.resultImageUrl != null && d.resultImageUrl!.isNotEmpty)
                  BeforeAfterSlider(
                    beforeUrl: d.originalImageUrl,
                    afterUrl: d.resultImageUrl!,
                    height: 420,
                  )
                else
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.network(
                      ApiClient.resolveUrl(d.originalImageUrl),
                      height: 360,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                  ),
                if (d.adPosterUrl != null && d.adPosterUrl!.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text('Saqlangan Reklama Posteri:',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  InkWell(
                    onTap: () => showStudioImageZoom(context, d.adPosterUrl!,
                        title: '${d.title} — Reklama posteri'),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.network(
                        ApiClient.resolveUrl(d.adPosterUrl!),
                        height: 220,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  'Ishlatilgan mahsulotlar: ${d.placements.map((p) => '${p.productName} (${p.zone})').join(', ')}',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 4),
                Text(
                  'Taxminiy qiymat: ${money(d.estimatedTotal)} • Xodim: ${d.createdByName ?? '-'}',
                  style: TextStyle(fontSize: 12.5, color: context.mutedColor),
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (d.resultImageUrl != null && d.resultImageUrl!.isNotEmpty)
            OutlinedButton.icon(
              onPressed: () => saveImageUrlToDisk(
                  context, d.resultImageUrl!, 'ai_dizayn_${d.id}.png'),
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('Natijani yuklab olish'),
            ),
          if (d.adPosterUrl != null && d.adPosterUrl!.isNotEmpty)
            OutlinedButton.icon(
              onPressed: () => saveImageUrlToDisk(
                  context, d.adPosterUrl!, 'reklama_poster_${d.id}.png'),
              icon: const Icon(Icons.campaign_rounded, size: 16),
              label: const Text('Posterni yuklab olish'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Yopish'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteDesign(StudioDesign d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Dizaynni o‘chirish'),
        content: Text('"${d.title}" o‘chirilsinmi?'),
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
    await widget.repo.deleteDesign(d.id);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.toLowerCase();
    final filtered = _designs.where((d) {
      if (_roomFilter != 'Barchasi' && d.roomType != _roomFilter) return false;
      if (_onlyPosters && (d.adPosterUrl ?? '').isEmpty) return false;
      if (q.isNotEmpty) {
        final hay =
            '${d.title} ${d.roomType} ${d.customerName ?? ''} ${d.createdByName ?? ''} ${d.placements.map((p) => p.productName).join(' ')}'
                .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.cardColor,
            borderRadius: BorderRadius.circular(14),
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
                  decoration: const InputDecoration(
                    hintText: 'Dizayn, mijoz, xodim yoki mahsulot...',
                    prefixIcon: Icon(Icons.search_rounded, size: 18),
                    isDense: true,
                  ),
                ),
              ),
              DropdownButton<String>(
                value: _roomFilter,
                items: ['Barchasi', ...studioRoomTypes]
                    .map((r) => DropdownMenuItem(value: r, child: Text(r)))
                    .toList(),
                onChanged: (v) => setState(() => _roomFilter = v ?? 'Barchasi'),
              ),
              FilterChip(
                label: const Text('Reklama posterlari'),
                selected: _onlyPosters,
                onSelected: (v) => setState(() => _onlyPosters = v),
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
                'Saqlangan dizaynlar hozircha yo‘q',
                style: TextStyle(color: context.mutedColor),
              ),
            ),
          )
        else
          Expanded(
            child: GridView.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 380,
                mainAxisExtent: 360,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
              ),
              itemCount: filtered.length,
              itemBuilder: (_, idx) {
                final d = filtered[idx];
                final thumb = ApiClient.resolveUrl(
                  d.resultImageUrl?.isNotEmpty == true
                      ? d.resultImageUrl
                      : d.originalImageUrl,
                );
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
                        onTap: () => _openBeforeAfter(d),
                        child: Stack(
                          children: [
                            SizedBox(
                              height: 170,
                              width: double.infinity,
                              child: Image.network(thumb, fit: BoxFit.cover),
                            ),
                            Positioned(
                              top: 8,
                              left: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  d.roomType,
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                            Positioned(
                              top: 8,
                              right: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: d.aiStatus == 'completed'
                                      ? const Color(0xFF10B981)
                                      : const Color(0xFFF59E0B),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  d.aiStatus == 'completed'
                                      ? 'AI Tayyor'
                                      : 'Demo',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800),
                                ),
                              ),
                            ),
                            if ((d.adPosterUrl ?? '').isNotEmpty)
                              Positioned(
                                bottom: 8,
                                right: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: AppColors.neonLime,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    'Reklama posteri bor',
                                    style: TextStyle(
                                        color: AppColors.ink,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w900),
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
                                d.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800, fontSize: 14),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${formatDate(d.createdAt)} • ${d.createdByName ?? '-'}',
                                style: TextStyle(
                                    fontSize: 11.5, color: context.mutedColor),
                              ),
                              if ((d.customerName ?? '').isNotEmpty)
                                Text(
                                  'Mijoz: ${d.customerName}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      color: context.mutedColor),
                                ),
                              const Spacer(),
                              Text(
                                money(d.estimatedTotal),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 14.5,
                                  color: Color(0xFF10B981),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () => _openBeforeAfter(d),
                                      icon: const Icon(Icons.compare_rounded,
                                          size: 15),
                                      label: const Text('Ko‘rish',
                                          style: TextStyle(fontSize: 11.5)),
                                    ),
                                  ),
                                  if (widget.canEdit) ...[
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: FilledButton.icon(
                                        onPressed: () => _openPosterBuilder(d),
                                        style: FilledButton.styleFrom(
                                          backgroundColor: AppColors.neonLime,
                                          foregroundColor: AppColors.ink,
                                        ),
                                        icon: const Icon(Icons.campaign_rounded,
                                            size: 15),
                                        label: const Text('Reklama',
                                            style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w800)),
                                      ),
                                    ),
                                  ],
                                  if (widget.canDelete)
                                    IconButton(
                                      onPressed: () => _deleteDesign(d),
                                      icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          size: 18,
                                          color: AppColors.danger),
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
              },
            ),
          ),
      ],
    );
  }
}
