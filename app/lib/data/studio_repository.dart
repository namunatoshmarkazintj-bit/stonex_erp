import '../domain/studio_models.dart';
import 'api_client.dart';

class StudioRepository {
  StudioRepository(this._api);
  final ApiClient _api;

  Future<String> uploadImage(
    List<int> bytes,
    String filename, {
    String folder = 'rooms',
  }) async {
    final res = await _api.uploadFile(
      '/studio/upload-image?folder=$folder',
      bytes,
      filename,
    ) as Map<String, dynamic>;
    return (res['image_url'] ?? '').toString();
  }

  Future<StudioDashboard> dashboard() async {
    final res = await _api.get('/studio/dashboard') as Map<String, dynamic>;
    return StudioDashboard.fromJson(res);
  }

  Future<List<StudioCatalogItem>> catalog({String? q, String? category}) async {
    final query = <String, String>{
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      if (category != null && category != 'Barchasi') 'category': category,
    };
    final res = await _api.get('/studio/catalog', query: query) as List;
    return res
        .map((e) => StudioCatalogItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<StudioCatalogItem> updateCatalogMeta(
    int productId, {
    String? materialType,
    String? shortDescription,
    String? frontImageUrl,
    String? backImageUrl,
    String? sideImageUrl,
    List<String> extraImages = const [],
  }) async {
    final res = await _api.put('/studio/catalog/$productId', body: {
      'material_type': materialType,
      'short_description': shortDescription,
      'front_image_url': frontImageUrl,
      'back_image_url': backImageUrl,
      'side_image_url': sideImageUrl,
      'extra_images': extraImages,
    }) as Map<String, dynamic>;
    return StudioCatalogItem.fromJson(res);
  }

  Future<List<StudioFinishedProduct>> finishedProducts({
    String? category,
    String? q,
  }) async {
    final query = <String, String>{
      if (category != null && category != 'Barchasi') 'category': category,
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
    };
    final res = await _api.get('/studio/finished', query: query) as List;
    return res
        .map((e) => StudioFinishedProduct.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<StudioFinishedProduct> createFinishedProduct({
    required String name,
    required String category,
    String? materialUsed,
    List<String> images = const [],
    String? description,
    required double price,
    String pricingMethod = 'm2',
    String? productionInfo,
  }) async {
    final res = await _api.post('/studio/finished', body: {
      'name': name,
      'category': category,
      'material_used': materialUsed,
      'images': images,
      'description': description,
      'price': price,
      'pricing_method': pricingMethod,
      'production_info': productionInfo,
    }) as Map<String, dynamic>;
    return StudioFinishedProduct.fromJson(res);
  }

  Future<StudioFinishedProduct> updateFinishedProduct(
    int id, {
    required String name,
    required String category,
    String? materialUsed,
    List<String> images = const [],
    String? description,
    required double price,
    String pricingMethod = 'm2',
    String? productionInfo,
  }) async {
    final res = await _api.patch('/studio/finished/$id', body: {
      'name': name,
      'category': category,
      'material_used': materialUsed,
      'images': images,
      'description': description,
      'price': price,
      'pricing_method': pricingMethod,
      'production_info': productionInfo,
    }) as Map<String, dynamic>;
    return StudioFinishedProduct.fromJson(res);
  }

  Future<void> deleteFinishedProduct(int id) async {
    await _api.delete('/studio/finished/$id');
  }

  Future<List<StudioDesign>> designs({
    String? q,
    String? roomType,
    String? orderStatus,
    int? customerId,
  }) async {
    final query = <String, String>{
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      if (roomType != null && roomType != 'Barchasi') 'room_type': roomType,
      if (orderStatus != null && orderStatus != 'Barchasi')
        'order_status': orderStatus,
      if (customerId != null) 'customer_id': customerId.toString(),
    };
    final res = await _api.get('/studio/designs', query: query) as List;
    return res
        .map((e) => StudioDesign.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<StudioDesign> generateDesign({
    String? title,
    required String roomType,
    required String originalImageUrl,
    required List<StudioPlacement> placements,
    int? customerId,
    String? customerName,
    String? customerPhone,
    String? notes,
  }) async {
    final res = await _api.post(
      '/studio/designs/generate',
      timeout: const Duration(seconds: 100),
      body: {
        'title': title,
        'room_type': roomType,
        'original_image_url': originalImageUrl,
        'placements': placements.map((e) => e.toInputJson()).toList(),
        'customer_id': customerId,
        'customer_name': customerName,
        'customer_phone': customerPhone,
        'notes': notes,
      },
    ) as Map<String, dynamic>;
    return StudioDesign.fromJson(res);
  }

  Future<StudioDesign> regenerateDesign(int id) async {
    final res = await _api.post(
      '/studio/designs/$id/regenerate',
      timeout: const Duration(seconds: 100),
    ) as Map<String, dynamic>;
    return StudioDesign.fromJson(res);
  }

  Future<StudioDesign> updateDesign(
    int id, {
    String? title,
    int? customerId,
    String? customerName,
    String? customerPhone,
    String? notes,
    String? orderStatus,
    String? adPosterUrl,
    List<StudioPlacement>? placements,
  }) async {
    final res = await _api.patch('/studio/designs/$id', body: {
      if (title != null) 'title': title,
      if (customerId != null) 'customer_id': customerId,
      if (customerName != null) 'customer_name': customerName,
      if (customerPhone != null) 'customer_phone': customerPhone,
      if (notes != null) 'notes': notes,
      if (orderStatus != null) 'order_status': orderStatus,
      if (adPosterUrl != null) 'ad_poster_url': adPosterUrl,
      if (placements != null)
        'placements': placements.map((e) => e.toInputJson()).toList(),
    }) as Map<String, dynamic>;
    return StudioDesign.fromJson(res);
  }

  Future<void> deleteDesign(int id) async {
    await _api.delete('/studio/designs/$id');
  }

  Future<StudioDesign> createSaleFromDesign(
    int id, {
    double paid = 0,
    String paymentMethod = 'naqd',
    String? note,
  }) async {
    final res = await _api.post('/studio/designs/$id/create-sale', body: {
      'paid': paid,
      'payment_method': paymentMethod,
      'note': note,
    }) as Map<String, dynamic>;
    return StudioDesign.fromJson(res);
  }

  Future<StudioSettings> settings() async {
    final res = await _api.get('/studio/settings') as Map<String, dynamic>;
    return StudioSettings.fromJson(res);
  }

  Future<StudioSettings> updateSettings({
    required String companyName,
    required String companyPhone,
  }) async {
    final res = await _api.put(
      '/studio/settings?company_name=${Uri.encodeQueryComponent(companyName)}&company_phone=${Uri.encodeQueryComponent(companyPhone)}',
    ) as Map<String, dynamic>;
    return StudioSettings.fromJson(res);
  }
}
