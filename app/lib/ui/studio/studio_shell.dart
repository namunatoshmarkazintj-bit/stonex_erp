import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import '../../data/app_updater.dart';
import 'studio_showcase.dart';
import 'studio_theme.dart';

class AiReklamaStudioScreen extends StatefulWidget {
  const AiReklamaStudioScreen({super.key});

  @override
  State<AiReklamaStudioScreen> createState() => _AiReklamaStudioScreenState();
}

class _AiReklamaStudioScreenState extends State<AiReklamaStudioScreen> {
  late final StudioRepository _repo = StudioRepository(appApiClient);
  int _tab = 0;
  // Chap paneldagi bo'limlar: ochiq — nomi bilan, yopiq — faqat ikonkalar (holat eslab qolinadi)
  static bool _sidebarOpen = true;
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
    // Reklama Studio alohida ochilganda ham yangi versiya taklif qilinadi
    if (AppUpdater.isSupported) {
      Future.delayed(const Duration(seconds: 4), () {
        if (mounted) AppUpdater.instance.checkOnStart(context);
      });
    }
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
        builder: (context) {
          final narrow = MediaQuery.sizeOf(context).width < 600;
          final home = _tab == 0;
          final content = home
              // Bosh sahifa: mahsulotlar butun maydonda (do'kondagi mijozlar uchun vitrina)
              ? StudioShowcase(
                  load: () => _repo.catalog(),
                  onOpenCatalog: () => setState(() => _tab = 1),
                  fullBleed: true,
                  onFullscreen: (id) => _openFullscreen(context, id),
                )
              : Padding(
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
                );
          return ColoredBox(
            color: context.scaffoldBg,
            child: narrow
                // Telefonda: yuqorida ixcham ikonka-menyu, pastda kontent
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildTopIcons(context, visibleTabs, isKiosk),
                      Expanded(child: content),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      RepaintBoundary(
                          child: _buildSidebar(context, visibleTabs, isKiosk)),
                      Expanded(child: RepaintBoundary(child: content)),
                    ],
                  ),
          );
        },
      ),
    );
  }

  /// Vitrinani butun oynada ochadi (ERP menyusi ham yopiladi). Esc yoki «×» bilan chiqiladi.
  void _openFullscreen(BuildContext context, int productId) {
    Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, _, __) => StudioTheme(
        child: Builder(
          builder: (ctx) => CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  Navigator.of(ctx).maybePop(),
            },
            child: Focus(
              autofocus: true,
              child: Scaffold(
                backgroundColor: StudioColors.night,
                body: StudioShowcase(
                  load: () => _repo.catalog(),
                  fullBleed: true,
                  initialProductId: productId,
                  onClose: () => Navigator.of(ctx).maybePop(),
                ),
              ),
            ),
          ),
        ),
      ),
      transitionsBuilder: (_, a, __, child) =>
          FadeTransition(opacity: a, child: child),
    ));
  }

  /// Chap panel: ochiq — ikonka va nom, yopiq — faqat ikonka (nomi ustiga kelganda chiqadi).
  Widget _buildSidebar(BuildContext context,
      List<(IconData, String, String)> tabs, bool isKiosk) {
    final s = _settings;
    // Animatsiyasiz: kenglik bir martada o'zgaradi. Animatsiya har kadrda og'ir vitrinani
    // (xira fon, 3D, rasmlar) qayta chizib, ilovani qotirardi.
    return Container(
      width: _sidebarOpen ? 236 : 68,
      decoration: BoxDecoration(
        color: context.scaffoldBg,
        border: Border(right: BorderSide(color: context.goldBorder)),
      ),
      // Nomlar faqat panel haqiqatan kengayganda (animatsiya paytida toshib ketmasin)
      child: LayoutBuilder(builder: (context, c) {
        final open = _sidebarOpen && c.maxWidth >= 200;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(open ? 18 : 10, 16, 6, 10),
              child: Row(
                children: [
                  if (open)
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('AI REKLAMA STUDIO',
                              maxLines: 1,
                              overflow: TextOverflow.fade,
                              softWrap: false,
                              style: studioHeading(context, 16).copyWith(
                                  color: context.goldInk,
                                  fontWeight: FontWeight.w700)),
                          Text('Sifat va nafislik uyg‘unligi',
                              maxLines: 1,
                              overflow: TextOverflow.fade,
                              softWrap: false,
                              style: TextStyle(
                                  fontFamily: studioSerifFont,
                                  fontSize: 12,
                                  color: context.inkColor)),
                        ],
                      ),
                    ),
                  IconButton(
                    tooltip: _sidebarOpen ? 'Menyuni yopish' : 'Menyuni ochish',
                    onPressed: () =>
                        setState(() => _sidebarOpen = !_sidebarOpen),
                    icon: Icon(
                        open ? Icons.menu_open_rounded : Icons.menu_rounded,
                        color: context.goldInk),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: context.goldBorder),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                padding: EdgeInsets.symmetric(horizontal: open ? 10 : 8),
                children: [
                  for (int i = 0; i < tabs.length; i++)
                    _sideItem(context, tabs[i].$1, tabs[i].$2, _tab == i, open,
                        () => setState(() => _tab = i)),
                ],
              ),
            ),
            if (s != null)
              Tooltip(
                message: s.aiConfigured
                    ? 'AI ulangan (${s.aiProvider})'
                    : 'Demo rejim (API kalit kiritilmagan)',
                child: Container(
                  margin: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: context.goldWash,
                    borderRadius: BorderRadius.circular(2),
                    border: Border.all(color: context.goldBorder),
                  ),
                  child: Row(
                    mainAxisAlignment: open
                        ? MainAxisAlignment.start
                        : MainAxisAlignment.center,
                    children: [
                      Icon(
                          s.aiConfigured
                              ? Icons.auto_awesome_outlined
                              : Icons.info_outline_rounded,
                          size: 15,
                          color: context.goldInk),
                      if (open) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            s.aiConfigured
                                ? 'AI ulangan (${s.aiProvider})'
                                : 'Demo rejim',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: context.goldInk),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            if (isKiosk)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                child: _sideItem(context, Icons.logout_rounded, 'Chiqish',
                    false, open, () => context.read<AuthController>().logout()),
              ),
            const SizedBox(height: 6),
          ],
        );
      }),
    );
  }

  Widget _sideItem(BuildContext context, IconData icon, String label,
      bool selected, bool open, VoidCallback onTap) {
    final color = selected ? context.goldInk : context.navColor;
    final item = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(2),
      child: Container(
        height: 46,
        margin: const EdgeInsets.only(bottom: 4),
        padding: EdgeInsets.symmetric(horizontal: open ? 12 : 0),
        decoration: BoxDecoration(
          color: selected ? context.goldWash : Colors.transparent,
          borderRadius: BorderRadius.circular(2),
          border: Border(
            left: BorderSide(
                width: 2.5,
                color: selected ? context.gold : Colors.transparent),
          ),
        ),
        child: Row(
          mainAxisAlignment:
              open ? MainAxisAlignment.start : MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 20,
                color: selected ? context.goldInk : context.mutedColor),
            if (open) ...[
              const SizedBox(width: 12),
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13.5,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                        color: color)),
              ),
            ],
          ],
        ),
      ),
    );
    return open ? item : Tooltip(message: label, child: item);
  }

  /// Telefon: bo'limlar yuqorida ikonkalar qatori (nomi ustiga bosib turganda chiqadi).
  Widget _buildTopIcons(BuildContext context,
      List<(IconData, String, String)> tabs, bool isKiosk) {
    return Container(
      decoration: BoxDecoration(
        color: context.scaffoldBg,
        border: Border(bottom: BorderSide(color: context.goldBorder)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (int i = 0; i < tabs.length; i++)
                  IconButton(
                    tooltip: tabs[i].$2,
                    onPressed: () => setState(() => _tab = i),
                    icon: Icon(tabs[i].$1,
                        color:
                            _tab == i ? context.goldInk : context.mutedColor),
                  ),
              ]),
            ),
          ),
          if (isKiosk)
            IconButton(
              onPressed: () => context.read<AuthController>().logout(),
              icon: const Icon(Icons.logout_rounded, size: 20),
              tooltip: 'Chiqish',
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
          StudioShowcase(
            load: () => _repo.catalog(),
            onOpenCatalog: () => setState(() => _tab = 1),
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
