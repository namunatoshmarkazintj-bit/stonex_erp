import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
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
import 'studio_theme.dart';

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
    (Icons.dashboard_rounded, 'Bosh sahifa', 'Studio ko‘rsatkichlari.'),
    (
      Icons.collections_bookmark_rounded,
      'Mahsulotlar katalogi',
      'Makoningizga mos tanlov.'
    ),
    (Icons.architecture_rounded, 'Tayyor mahsulotlar', 'Tayyor ishlarimiz.'),
    (
      Icons.auto_awesome_rounded,
      'AI Interyer Designer',
      'Xonangizni yangicha ko‘ring.'
    ),
    (
      Icons.photo_library_rounded,
      'Dizaynlar galereyasi',
      'Yaratilgan dizaynlar.'
    ),
    (
      Icons.people_alt_rounded,
      'Mijozlar dizaynlari',
      'Mijozlar va buyurtmalar.'
    ),
    (Icons.settings_rounded, 'Sozlamalar', 'Studio sozlamalari.'),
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
    final canCreateSale = role == Role.master ||
        role == Role.admin ||
        role == Role.boshliq ||
        role == Role.kassir;
    final canDelete =
        role == Role.master || role == Role.admin || role == Role.boshliq;
    final visibleTabs = isKiosk ? _tabs.sublist(0, 5) : _tabs;

    // Builder: ichidagi oynalar va dialoglar Studio mavzusini olishi uchun
    return StudioTheme(
      child: Builder(
        builder: (context) => ColoredBox(
          color: context.scaffoldBg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildNavbar(context, visibleTabs, isKiosk),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 20, 28, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildPageHeading(context),
                      const SizedBox(height: 18),
                      Expanded(
                        child: _buildCurrentTab(context, canEditCatalog,
                            canDesign, canCreateSale, canDelete),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Saytdagi yuqori menyu: nom chapda, bo'limlar tagiga tilla chiziq bilan.
  Widget _buildNavbar(BuildContext context,
      List<(IconData, String, String)> tabs, bool isKiosk) {
    final s = _settings;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Container(
      decoration: BoxDecoration(
        color: context.scaffoldBg,
        border: Border(bottom: BorderSide(color: context.goldBorder)),
      ),
      padding: const EdgeInsets.fromLTRB(28, 16, 28, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 14,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'AI REKLAMA STUDIO',
                      style: studioHeading(context, narrow ? 17 : 24).copyWith(
                          color: context.goldInk, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'Sifat va nafislik uyg‘unligi',
                      style: TextStyle(
                        fontFamily: studioSerifFont,
                        fontSize: narrow ? 12.5 : 15,
                        color: context.inkColor,
                      ),
                    ),
                  ],
                ),
              ),
              if (s != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: context.goldWash,
                    borderRadius: BorderRadius.circular(2),
                    border: Border.all(color: context.goldBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        s.aiConfigured
                            ? Icons.auto_awesome_outlined
                            : Icons.info_outline_rounded,
                        size: 14,
                        color: context.goldInk,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        s.aiConfigured
                            ? 'AI ulangan (${s.aiProvider})'
                            : (narrow
                                ? 'Demo rejim'
                                : 'Demo rejim (API kalit kiritilmagan)'),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: context.goldInk,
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
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (int i = 0; i < tabs.length; i++)
                  InkWell(
                    onTap: () => setState(() => _tab = i),
                    child: Container(
                      margin: const EdgeInsets.only(right: 30),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            width: 1.5,
                            color:
                                _tab == i ? context.gold : Colors.transparent,
                          ),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(tabs[i].$1,
                              size: 16,
                              color: _tab == i
                                  ? context.goldInk
                                  : context.mutedColor),
                          const SizedBox(width: 7),
                          Text(
                            tabs[i].$2,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight:
                                  _tab == i ? FontWeight.w600 : FontWeight.w500,
                              color: _tab == i
                                  ? context.goldInk
                                  : context.navColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Saytdagi sahifa sarlavhasi: nuqta, kichik yozuv va yirik sarlavha.
  Widget _buildPageHeading(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 5,
                height: 5,
                decoration:
                    BoxDecoration(color: context.gold, shape: BoxShape.circle),
              ),
              const SizedBox(width: 10),
              Text(_tabs[_tab].$2.toUpperCase(), style: studioEyebrow(context)),
            ],
          ),
          const SizedBox(height: 8),
          Text(_tabs[_tab].$3, style: studioHeading(context, 30)),
        ],
      );

  Widget _buildCurrentTab(
    BuildContext context,
    bool canEditCatalog,
    bool canDesign,
    bool canCreateSale,
    bool canDelete,
  ) {
    switch (_tab) {
      case 0:
        return _buildDashboard(context);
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
        return _buildSettingsTab(context, canEditCatalog);
      default:
        return _buildDashboard(context);
    }
  }

  Widget _buildDashboard(BuildContext context) {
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
                _statCard(context, 'Katalogdagi tovarlar', '${d.catalogCount}',
                    Icons.inventory_2_rounded),
                _statCard(context, '3 tomonlama rasm', '${d.with3dViewsCount}',
                    Icons.view_in_ar_rounded),
                _statCard(context, 'Tayyor mahsulotlar',
                    '${d.finishedProductsCount}', Icons.architecture_rounded),
                _statCard(context, 'Yaratilgan dizaynlar', '${d.designsCount}',
                    Icons.auto_awesome_rounded),
                _statCard(context, 'Mijozga biriktirilgan',
                    '${d.linkedCustomersCount}', Icons.people_alt_rounded),
                _statCard(context, 'Reklama posterlari', '${d.adPostersCount}',
                    Icons.campaign_rounded),
              ];
              final cols = constraints.maxWidth >= 1150
                  ? 6
                  : (constraints.maxWidth >= 700 ? 3 : 2);
              final cardWidth = (constraints.maxWidth - (cols - 1) * 14) / cols;
              return Wrap(
                spacing: 14,
                runSpacing: 14,
                children: [
                  for (final c in cards)
                    SizedBox(width: cardWidth, height: 104, child: c),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                Text('So‘nggi AI dizaynlar', style: studioHeading(context, 20)),
                FilledButton.icon(
                  onPressed: () => setState(() => _tab = 3),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Yangi AI dizayn yaratish',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (d.recentDesigns.isEmpty)
            Container(
              padding: const EdgeInsets.all(28),
              width: double.infinity,
              decoration: BoxDecoration(
                color: context.cardColor,
                borderRadius: BorderRadius.circular(2),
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
                    borderRadius: BorderRadius.circular(2),
                    child: Container(
                      width: 280,
                      decoration: BoxDecoration(
                        color: context.cardColor,
                        borderRadius: BorderRadius.circular(2),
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
                                        fontWeight: FontWeight.w600)),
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

  Widget _statCard(
          BuildContext context, String title, String value, IconData icon) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          color: context.cardColor,
          borderRadius: BorderRadius.circular(2),
          border: Border.all(color: context.goldBorder),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  value.padLeft(2, '0'),
                  style: TextStyle(
                    fontFamily: studioSerifFont,
                    fontSize: 30,
                    height: 1.1,
                    color: context.goldInk,
                  ),
                ),
                Icon(icon, color: context.gold, size: 20),
              ],
            ),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: context.mutedColor),
            ),
          ],
        ),
      );

  Widget _buildSettingsTab(BuildContext context, bool canEdit) {
    final s = _settings;
    return SingleChildScrollView(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 640),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: context.cardColor,
          borderRadius: BorderRadius.circular(2),
          border: Border.all(color: context.borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('AI API va reklama sozlamalari',
                style: studioHeading(context, 20)),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: context.goldWash,
                borderRadius: BorderRadius.circular(2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s?.aiConfigured == true
                        ? 'AI API faol: ${s?.aiProvider} (${s?.aiModel})'
                        : 'AI API kaliti (GEMINI_API_KEY) serverda sozlanmagan (Demo rejim)',
                    style: const TextStyle(fontWeight: FontWeight.w600),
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
                icon: const Icon(Icons.save_rounded, size: 18),
                label: const Text('Saqlash',
                    style: TextStyle(fontWeight: FontWeight.w600)),
              ),
          ],
        ),
      ),
    );
  }
}
