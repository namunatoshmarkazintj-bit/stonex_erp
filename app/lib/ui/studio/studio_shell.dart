import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/api_client.dart';
import '../../data/repository_factory.dart';
import '../../data/studio_repository.dart';
import '../../domain/models.dart';
import '../../domain/studio_models.dart';
import '../../state/auth_controller.dart';
import '../common.dart';
import 'studio_catalog_tab.dart';
import 'studio_customers_tab.dart';
import 'studio_designer_tab.dart';
import 'studio_finished_tab.dart';
import 'studio_gallery_tab.dart';

class AiReklamaStudioScreen extends StatefulWidget {
  const AiReklamaStudioScreen({super.key});

  @override
  State<AiReklamaStudioScreen> createState() => _AiReklamaStudioScreenState();
}

class _AiReklamaStudioScreenState extends State<AiReklamaStudioScreen> {
  late final StudioRepository _repo = StudioRepository(appApiClient);
  int _tab = 0;
  StudioDashboard? _dash;
  StudioSettings? _settings;
  bool _loadingDash = true;
  StudioCatalogItem? _designerSeedProduct;

  final _companyNameCtrl = TextEditingController();
  final _companyPhoneCtrl = TextEditingController();
  bool _savingSettings = false;

  static const _tabs = [
    (Icons.dashboard_rounded, 'Dashboard'),
    (Icons.collections_bookmark_rounded, 'Mahsulotlar katalogi'),
    (Icons.architecture_rounded, 'Tayyor mahsulotlar'),
    (Icons.auto_awesome_rounded, 'AI Interyer Designer'),
    (Icons.photo_library_rounded, 'Dizaynlar galereyasi'),
    (Icons.people_alt_rounded, 'Mijozlar dizaynlari'),
    (Icons.settings_rounded, 'Sozlamalar'),
  ];

  @override
  void initState() {
    super.initState();
    _loadDashboardAndSettings();
  }

  @override
  void dispose() {
    _companyNameCtrl.dispose();
    _companyPhoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDashboardAndSettings() async {
    setState(() => _loadingDash = true);
    try {
      final res = await Future.wait([
        _repo.dashboard(),
        _repo.settings(),
      ]);
      if (mounted) {
        final s = res[1] as StudioSettings;
        setState(() {
          _dash = res[0] as StudioDashboard;
          _settings = s;
          _companyNameCtrl.text = s.companyName;
          _companyPhoneCtrl.text = s.companyPhone;
          _loadingDash = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingDash = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthController>().user;
    final role = user?.role ?? Role.ishchi;
    final isKiosk = role == Role.studio;
    final canEditCatalog = role == Role.master ||
        role == Role.admin ||
        role == Role.boshliq ||
        role == Role.ishBoshqaruvchi;
    final canDesign = canEditCatalog || role == Role.kassir || isKiosk;
    final canCreateSale =
        role == Role.master || role == Role.admin || role == Role.boshliq || role == Role.kassir;
    final canDelete = role == Role.master || role == Role.admin || role == Role.boshliq;
    final visibleTabs = isKiosk ? _tabs.sublist(0, 5) : _tabs;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Studio Header + 7 Navigation Tabs
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: context.cardColor,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: context.borderColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.neonLime,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.auto_awesome_rounded,
                          color: AppColors.ink, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'AI REKLAMA STUDIO',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: context.inkColor,
                            ),
                          ),
                          Text(
                            '3D Katalog • Tayyor mahsulotlar • AI Interyer Designer • Reklama posterlari',
                            style: TextStyle(
                                fontSize: 12, color: context.mutedColor),
                          ),
                        ],
                      ),
                    ),
                    if (_settings != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: _settings!.aiConfigured
                              ? const Color(0xFF10B981).withValues(alpha: 0.14)
                              : const Color(0xFFF59E0B).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _settings!.aiConfigured
                                  ? Icons.check_circle_rounded
                                  : Icons.info_outline_rounded,
                              size: 15,
                              color: _settings!.aiConfigured
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFFD97706),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _settings!.aiConfigured
                                  ? 'AI Ulangan (${_settings!.aiProvider})'
                                  : 'Demo rejim (API kalit kiritilmagan)',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: _settings!.aiConfigured
                                    ? const Color(0xFF10B981)
                                    : const Color(0xFFD97706),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (isKiosk) ...[
                      const SizedBox(width: 8),
                      IconButton(
                        onPressed: () => context.read<AuthController>().logout(),
                        icon: const Icon(Icons.logout_rounded, size: 20),
                        tooltip: 'Chiqish',
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (int i = 0; i < visibleTabs.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: InkWell(
                            onTap: () => setState(() => _tab = i),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 13, vertical: 8),
                              decoration: BoxDecoration(
                                color: _tab == i
                                    ? AppColors.neonLime
                                    : (context.isDark
                                        ? const Color(0xFF161B22)
                                        : const Color(0xFFF1F5F9)),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: _tab == i
                                      ? AppColors.neonLime
                                      : context.borderColor,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    visibleTabs[i].$1,
                                    size: 16,
                                    color: _tab == i
                                        ? AppColors.ink
                                        : context.mutedColor,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    visibleTabs[i].$2,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: _tab == i
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                      color: _tab == i
                                          ? AppColors.ink
                                          : context.inkColor,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(child: _buildCurrentTab(canEditCatalog, canDesign, canCreateSale, canDelete)),
        ],
      ),
    );
  }

  Widget _buildCurrentTab(
    bool canEditCatalog,
    bool canDesign,
    bool canCreateSale,
    bool canDelete,
  ) {
    switch (_tab) {
      case 0:
        return _buildDashboard();
      case 1:
        return StudioCatalogTab(
          repo: _repo,
          canEdit: canEditCatalog,
          onUseInDesigner: (item) {
            setState(() {
              _designerSeedProduct = item;
              _tab = 3;
            });
          },
        );
      case 2:
        return StudioFinishedTab(repo: _repo, canEdit: canEditCatalog);
      case 3:
        return StudioDesignerTab(
          repo: _repo,
          initialProduct: _designerSeedProduct,
          onDesignSaved: _loadDashboardAndSettings,
        );
      case 4:
        return StudioGalleryTab(
          repo: _repo,
          canEdit: canDesign,
          canDelete: canDelete,
        );
      case 5:
        return StudioCustomersTab(
          repo: _repo,
          canEdit: canDesign,
          canCreateSale: canCreateSale,
        );
      case 6:
        return _buildSettingsTab(canEditCatalog);
      default:
        return _buildDashboard();
    }
  }

  Widget _buildDashboard() {
    if (_loadingDash) {
      return const Center(child: CircularProgressIndicator());
    }
    final d = _dash;
    if (d == null) {
      return Center(
        child: FilledButton.icon(
          onPressed: _loadDashboardAndSettings,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Qayta yuklash'),
        ),
      );
    }

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final cards = [
                _statCard('Katalogdagi tovarlar', '${d.catalogCount}',
                    Icons.inventory_2_rounded, const Color(0xFF0284C7)),
                _statCard('3 tomonlama rasm', '${d.with3dViewsCount}',
                    Icons.view_in_ar_rounded, const Color(0xFF10B981)),
                _statCard('Tayyor mahsulotlar', '${d.finishedProductsCount}',
                    Icons.architecture_rounded, const Color(0xFF8B5CF6)),
                _statCard('Yaratilgan dizaynlar', '${d.designsCount}',
                    Icons.auto_awesome_rounded, const Color(0xFFF59E0B)),
                _statCard('Mijozga biriktirilgan', '${d.linkedCustomersCount}',
                    Icons.people_alt_rounded, const Color(0xFFEC4899)),
                _statCard('Reklama posterlari', '${d.adPostersCount}',
                    Icons.campaign_rounded, const Color(0xFF14B8A6)),
              ];
              final cols = constraints.maxWidth >= 1150
                  ? 6
                  : (constraints.maxWidth >= 700 ? 3 : 2);
              final cardWidth =
                  (constraints.maxWidth - (cols - 1) * 14) / cols;
              return Wrap(
                spacing: 14,
                runSpacing: 14,
                children: [
                  for (final c in cards)
                    SizedBox(width: cardWidth, height: 88, child: c),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Text(
                'So‘nggi AI Dizaynlar',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: context.inkColor),
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: () => setState(() => _tab = 3),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.neonLime,
                  foregroundColor: AppColors.ink,
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Yangi AI dizayn yaratish',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (d.recentDesigns.isEmpty)
            Container(
              padding: const EdgeInsets.all(28),
              width: double.infinity,
              decoration: BoxDecoration(
                color: context.cardColor,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: context.borderColor),
              ),
              child: Text(
                'Hozircha AI dizaynlar yaratilmagan. «AI Interyer Designer» bo‘limidan boshlang!',
                textAlign: TextAlign.center,
                style: TextStyle(color: context.mutedColor),
              ),
            )
          else
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                for (final item in d.recentDesigns)
                  InkWell(
                    onTap: () => setState(() => _tab = 4),
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: 280,
                      decoration: BoxDecoration(
                        color: context.cardColor,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: context.borderColor),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Image.network(
                            ApiClient.resolveUrl(
                              item.resultImageUrl?.isNotEmpty == true
                                  ? item.resultImageUrl
                                  : item.originalImageUrl,
                            ),
                            height: 140,
                            width: double.infinity,
                            fit: BoxFit.cover,
                          ),
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800)),
                                Text(
                                  '${item.roomType} • ${money(item.estimatedTotal)}',
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      color: context.mutedColor),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _statCard(String title, String value, IconData icon, Color color) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: context.cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: context.borderColor),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(value,
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: context.inkColor)),
                  Text(title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: 11.5, color: context.mutedColor)),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _buildSettingsTab(bool canEdit) {
    final s = _settings;
    return SingleChildScrollView(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 640),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: context.cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: context.borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('AI API va Reklama Sozlamalari',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (s?.aiConfigured == true
                        ? const Color(0xFF10B981)
                        : const Color(0xFFF59E0B))
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s?.aiConfigured == true
                        ? 'AI API faol: ${s?.aiProvider} (${s?.aiModel})'
                        : 'AI API kaliti (GEMINI_API_KEY) serverda sozlanmagan (Demo rejim)',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Xavfsizlik uchun API kalitlar frontendda saqlanmaydi. Backend muhit o‘zgaruvchilarida GEMINI_API_KEY (va ixtiyoriy GEMINI_IMAGE_MODEL) ni kiriting.',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _companyNameCtrl,
              enabled: canEdit,
              decoration: const InputDecoration(
                  labelText: 'Reklama posteri uchun kompaniya nomi'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _companyPhoneCtrl,
              enabled: canEdit,
              decoration: const InputDecoration(
                  labelText: 'Reklama posteri uchun telefon raqami'),
            ),
            const SizedBox(height: 16),
            if (canEdit)
              FilledButton.icon(
                onPressed: _savingSettings
                    ? null
                    : () async {
                        setState(() => _savingSettings = true);
                        try {
                          final updated = await _repo.updateSettings(
                            companyName: _companyNameCtrl.text.trim(),
                            companyPhone: _companyPhoneCtrl.text.trim(),
                          );
                          if (mounted) {
                            setState(() {
                              _settings = updated;
                              _savingSettings = false;
                            });
                            showMessage(context, 'Sozlamalar saqlandi');
                          }
                        } catch (e) {
                          if (mounted) {
                            setState(() => _savingSettings = false);
                            showMessage(context, 'Xatolik: $e', error: true);
                          }
                        }
                      },
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.neonLime,
                  foregroundColor: AppColors.ink,
                ),
                icon: const Icon(Icons.save_rounded, size: 18),
                label: const Text('Saqlash',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
          ],
        ),
      ),
    );
  }
}
