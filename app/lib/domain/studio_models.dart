import '../domain/models.dart';

const List<String> studioRoomTypes = [
  'Hammom',
  'Oshxona',
  'Mehmonxona',
  'Koridor',
  'Zinapoya',
  'Hovli',
  'Boshqa xona',
];

const List<String> studioPlacementZones = [
  'Polga',
  'Devorlarga',
  'Hammom poliga',
  'Hammom devoriga',
  'Oshxona devoriga',
  'Zinapoyaga',
  'Hovliga',
  'Dekor / Fasadga',
];

const List<String> studioFinishedCategories = [
  'Zinapoyalar',
  'Sokollar',
  'Deraza tokchalari',
  'Hovli kafellari',
  'Hammom dizaynlari',
  'Oshxona dizaynlari',
  'Devor qoplamalari',
  'Pol qoplamalari',
  'Maxsus buyurtmalar',
];

class StudioCatalogItem {
  final int productId;
  final String name;
  final String? sku;
  final String? qrCode;
  final String? category;
  final String? dimensions;
  final double price;
  final String unit;
  final String? color;
  final String? materialType;
  final String? shortDescription;
  final double stock;
  final String? imageUrl;
  final String? frontImageUrl;
  final String? backImageUrl;
  final String? sideImageUrl;
  final List<String> extraImages;

  const StudioCatalogItem({
    required this.productId,
    required this.name,
    this.sku,
    this.qrCode,
    this.category,
    this.dimensions,
    required this.price,
    required this.unit,
    this.color,
    this.materialType,
    this.shortDescription,
    required this.stock,
    this.imageUrl,
    this.frontImageUrl,
    this.backImageUrl,
    this.sideImageUrl,
    this.extraImages = const [],
  });

  String? get primaryImage =>
      (frontImageUrl != null && frontImageUrl!.isNotEmpty)
          ? frontImageUrl
          : imageUrl;

  bool get hasAllThreeViews =>
      (frontImageUrl?.isNotEmpty ?? false) &&
      (backImageUrl?.isNotEmpty ?? false) &&
      (sideImageUrl?.isNotEmpty ?? false);

  factory StudioCatalogItem.fromJson(Map<String, dynamic> j) =>
      StudioCatalogItem(
        productId: (j['product_id'] as num).toInt(),
        name: (j['name'] ?? '').toString(),
        sku: j['sku']?.toString(),
        qrCode: j['qr_code']?.toString(),
        category: j['category']?.toString(),
        dimensions: j['dimensions']?.toString(),
        price: parseNum(j['price']),
        unit: (j['unit'] ?? 'm2').toString(),
        color: j['color']?.toString(),
        materialType: j['material_type']?.toString(),
        shortDescription: j['short_description']?.toString(),
        stock: parseNum(j['stock']),
        imageUrl: j['image_url']?.toString(),
        frontImageUrl: j['front_image_url']?.toString(),
        backImageUrl: j['back_image_url']?.toString(),
        sideImageUrl: j['side_image_url']?.toString(),
        extraImages: (j['extra_images'] as List? ?? [])
            .map((e) => e.toString())
            .toList(),
      );
}

class StudioFinishedProduct {
  final int id;
  final String name;
  final String category;
  final String? materialUsed;
  final List<String> images;
  final String? description;
  final double price;
  final String pricingMethod;
  final String? productionInfo;
  final DateTime createdAt;

  const StudioFinishedProduct({
    required this.id,
    required this.name,
    required this.category,
    this.materialUsed,
    this.images = const [],
    this.description,
    required this.price,
    required this.pricingMethod,
    this.productionInfo,
    required this.createdAt,
  });

  factory StudioFinishedProduct.fromJson(Map<String, dynamic> j) =>
      StudioFinishedProduct(
        id: (j['id'] as num).toInt(),
        name: (j['name'] ?? '').toString(),
        category: (j['category'] ?? '').toString(),
        materialUsed: j['material_used']?.toString(),
        images:
            (j['images'] as List? ?? []).map((e) => e.toString()).toList(),
        description: j['description']?.toString(),
        price: parseNum(j['price']),
        pricingMethod: (j['pricing_method'] ?? 'm2').toString(),
        productionInfo: j['production_info']?.toString(),
        createdAt: DateTime.tryParse((j['created_at'] ?? '').toString()) ??
            DateTime.now(),
      );
}

class StudioPlacement {
  final int productId;
  final String productName;
  final String? productCode;
  final String? materialType;
  final String? color;
  final String zone;
  final String unit;
  final double unitPrice;
  final double areaM2;
  final double quantity;
  final double extraServiceCost;
  final double subtotal;
  final String? referenceImageUrl;

  const StudioPlacement({
    required this.productId,
    required this.productName,
    this.productCode,
    this.materialType,
    this.color,
    required this.zone,
    this.unit = 'm2',
    this.unitPrice = 0,
    this.areaM2 = 0,
    this.quantity = 0,
    this.extraServiceCost = 0,
    this.subtotal = 0,
    this.referenceImageUrl,
  });

  Map<String, dynamic> toInputJson() => {
        'product_id': productId,
        'zone': zone,
        'area_m2': areaM2,
        'quantity': quantity > 0 ? quantity : areaM2,
        'extra_service_cost': extraServiceCost,
      };

  factory StudioPlacement.fromJson(Map<String, dynamic> j) => StudioPlacement(
        productId: (j['product_id'] as num).toInt(),
        productName: (j['product_name'] ?? '').toString(),
        productCode: j['product_code']?.toString(),
        materialType: j['material_type']?.toString(),
        color: j['color']?.toString(),
        zone: (j['zone'] ?? 'Polga').toString(),
        unit: (j['unit'] ?? 'm2').toString(),
        unitPrice: parseNum(j['unit_price']),
        areaM2: parseNum(j['area_m2']),
        quantity: parseNum(j['quantity']),
        extraServiceCost: parseNum(j['extra_service_cost']),
        subtotal: parseNum(j['subtotal']),
        referenceImageUrl: j['reference_image_url']?.toString(),
      );
}

class StudioDesign {
  final int id;
  final String title;
  final String roomType;
  final String originalImageUrl;
  final String? resultImageUrl;
  final String? adPosterUrl;
  final String? promptUsed;
  final String aiProvider;
  final String aiStatus; // completed | demo | failed
  final String? aiMessage;
  final List<StudioPlacement> placements;
  final double estimatedTotal;
  final int? customerId;
  final String? customerName;
  final String? customerPhone;
  final String? notes;
  final String orderStatus;
  final int? saleId;
  final String? createdByName;
  final DateTime createdAt;

  const StudioDesign({
    required this.id,
    required this.title,
    required this.roomType,
    required this.originalImageUrl,
    this.resultImageUrl,
    this.adPosterUrl,
    this.promptUsed,
    this.aiProvider = 'gemini',
    this.aiStatus = 'demo',
    this.aiMessage,
    this.placements = const [],
    this.estimatedTotal = 0,
    this.customerId,
    this.customerName,
    this.customerPhone,
    this.notes,
    this.orderStatus = 'new',
    this.saleId,
    this.createdByName,
    required this.createdAt,
  });

  factory StudioDesign.fromJson(Map<String, dynamic> j) => StudioDesign(
        id: (j['id'] as num).toInt(),
        title: (j['title'] ?? '').toString(),
        roomType: (j['room_type'] ?? 'Mehmonxona').toString(),
        originalImageUrl: (j['original_image_url'] ?? '').toString(),
        resultImageUrl: j['result_image_url']?.toString(),
        adPosterUrl: j['ad_poster_url']?.toString(),
        promptUsed: j['prompt_used']?.toString(),
        aiProvider: (j['ai_provider'] ?? 'gemini').toString(),
        aiStatus: (j['ai_status'] ?? 'demo').toString(),
        aiMessage: j['ai_message']?.toString(),
        placements: (j['placements'] as List? ?? [])
            .map((e) => StudioPlacement.fromJson(e as Map<String, dynamic>))
            .toList(),
        estimatedTotal: parseNum(j['estimated_total']),
        customerId: (j['customer_id'] as num?)?.toInt(),
        customerName: j['customer_name']?.toString(),
        customerPhone: j['customer_phone']?.toString(),
        notes: j['notes']?.toString(),
        orderStatus: (j['order_status'] ?? 'new').toString(),
        saleId: (j['sale_id'] as num?)?.toInt(),
        createdByName: j['created_by_name']?.toString(),
        createdAt: DateTime.tryParse((j['created_at'] ?? '').toString()) ??
            DateTime.now(),
      );
}

class StudioSettings {
  final bool aiConfigured;
  final String aiProvider;
  final String aiModel;
  final String companyPhone;
  final String companyName;

  const StudioSettings({
    required this.aiConfigured,
    required this.aiProvider,
    required this.aiModel,
    required this.companyPhone,
    required this.companyName,
  });

  factory StudioSettings.fromJson(Map<String, dynamic> j) => StudioSettings(
        aiConfigured: j['ai_configured'] == true,
        aiProvider: (j['ai_provider'] ?? 'gemini').toString(),
        aiModel: (j['ai_model'] ?? 'gemini-2.5-flash-image').toString(),
        companyPhone: (j['company_phone'] ?? '+998 90 000 00 00').toString(),
        companyName: (j['company_name'] ?? 'Namuna Tosh Jilo').toString(),
      );
}

class StudioDashboard {
  final int catalogCount;
  final int with3dViewsCount;
  final int finishedProductsCount;
  final int designsCount;
  final int completedAiCount;
  final int linkedCustomersCount;
  final int adPostersCount;
  final bool aiConfigured;
  final List<StudioDesign> recentDesigns;

  const StudioDashboard({
    required this.catalogCount,
    required this.with3dViewsCount,
    required this.finishedProductsCount,
    required this.designsCount,
    required this.completedAiCount,
    required this.linkedCustomersCount,
    required this.adPostersCount,
    required this.aiConfigured,
    this.recentDesigns = const [],
  });

  factory StudioDashboard.fromJson(Map<String, dynamic> j) => StudioDashboard(
        catalogCount: (j['catalog_count'] as num?)?.toInt() ?? 0,
        with3dViewsCount: (j['with_3d_views_count'] as num?)?.toInt() ?? 0,
        finishedProductsCount:
            (j['finished_products_count'] as num?)?.toInt() ?? 0,
        designsCount: (j['designs_count'] as num?)?.toInt() ?? 0,
        completedAiCount: (j['completed_ai_count'] as num?)?.toInt() ?? 0,
        linkedCustomersCount:
            (j['linked_customers_count'] as num?)?.toInt() ?? 0,
        adPostersCount: (j['ad_posters_count'] as num?)?.toInt() ?? 0,
        aiConfigured: j['ai_configured'] == true,
        recentDesigns: (j['recent_designs'] as List? ?? [])
            .map((e) => StudioDesign.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}
