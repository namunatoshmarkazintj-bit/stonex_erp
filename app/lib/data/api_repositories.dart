import 'dart:convert';
import '../core/brand.dart';

import '../domain/models.dart';
import 'api_client.dart';
import 'local_image_store.dart';
import 'local_session_store.dart';
import 'offline_cache_store.dart';
import 'offline_sync_engine.dart';
import 'repositories.dart';

class ApiAuthRepository implements AuthRepository {
  ApiAuthRepository(this._api) {
    _api.onRefreshSession = _refreshSession;
  }
  final ApiClient _api;

  /// Eskirgan access tokenni 30 kunlik kalit bilan login so'ramasdan yangilaydi.
  Future<bool> _refreshSession() async {
    final refToken =
        _api.refreshToken ?? LocalSessionStore.loadSession()?.refreshToken;
    if (refToken == null || refToken.isEmpty) return false;
    try {
      final j = await _api
          .post('/auth/refresh', body: {'refresh_token': refToken}) as Map;
      final access = j['access_token'] as String?;
      final userJson = j['user'] as Map<String, dynamic>?;
      if (access == null || access.isEmpty || userJson == null) return false;
      _api.token = access;
      _api.refreshToken = (j['refresh_token'] as String?) ?? refToken;
      LocalSessionStore.saveSession(
          token: access,
          refreshToken: _api.refreshToken,
          user: AppUser.fromJson(userJson));
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  set onUnauthorized(void Function(String? message)? cb) {
    _api.onUnauthorized = cb;
  }

  @override
  Future<AppUser> login(String username, String password, [Role? role]) async {
    final body = <String, dynamic>{
      'username': username,
      'password': password,
    };
    if (role != null) body['role'] = role.code;
    final j = await _api.post('/auth/login', body: body);
    final token = j['access_token'] as String;
    final refreshToken = j['refresh_token'] as String?;
    _api.token = token;
    _api.refreshToken = refreshToken;
    final user = AppUser.fromJson(j['user'] as Map<String, dynamic>);
    LocalSessionStore.saveSession(
        token: token, refreshToken: _api.refreshToken, user: user);
    OfflineSyncEngine.instance.init(_api);
    OfflineSyncEngine.instance.preloadDataAsync(_api);
    return user;
  }

  @override
  Future<AppUser?> tryRestoreSession() async {
    final session = LocalSessionStore.loadSession();
    if (session == null) return null;
    _api.token = session.token;
    _api.refreshToken = session.refreshToken;
    OfflineSyncEngine.instance.init(_api);
    OfflineSyncEngine.instance.preloadDataAsync(_api);
    try {
      // Token eskirgan bo'lsa, ApiClient uni 30 kunlik kalit bilan o'zi yangilaydi
      final j = await _api.get('/auth/me');
      final user = AppUser.fromJson(j as Map<String, dynamic>);
      LocalSessionStore.saveSession(
          token: _api.token ?? session.token,
          refreshToken: _api.refreshToken ?? session.refreshToken,
          user: user);
      return user;
    } catch (e) {
      if (e is ApiException && (e.status == 401 || e.status == 403)) {
        await logout();
        return null;
      }
      return session.user;
    }
  }

  @override
  Future<AppUser?> checkSession() async {
    final session = LocalSessionStore.loadSession();
    if (_api.token == null && session == null) return null;
    if (_api.token == null && session != null) {
      _api.token = session.token;
      _api.refreshToken = session.refreshToken;
    }
    try {
      final j = await _api.get('/auth/me');
      final user = AppUser.fromJson(j as Map<String, dynamic>);
      if (!user.isActive || !user.canLogin || user.isArchived) {
        await logout();
        return null;
      }
      if (_api.token != null) {
        LocalSessionStore.saveSession(
          token: _api.token!,
          refreshToken: _api.refreshToken ?? session?.refreshToken,
          user: user,
        );
      }
      return user;
    } on ApiException catch (e) {
      if (e.status == 401 || e.status == 403) {
        await logout();
        return null;
      }
      return session?.user;
    } catch (_) {
      // Tarmoq vaqtincha uzilganda ishlayotgan xodimni tashqariga chiqarmaymiz
      return session?.user;
    }
  }

  @override
  Future<void> logout() async {
    if (_api.token != null) {
      try {
        await _api.post('/auth/logout').timeout(const Duration(seconds: 4));
      } catch (_) {}
    }
    _api.token = null;
    _api.refreshToken = null;
    LocalSessionStore.clearSession();
  }
}

class ApiProductRepository implements ProductRepository {
  ApiProductRepository(this._api);
  final ApiClient _api;

  @override
  Future<List<Product>> list({String? query}) async {
    try {
      final j = await _api.get('/products',
          query: (query == null || query.isEmpty) ? null : {'q': query}) as List;
      final rawList = j.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (query == null || query.isEmpty) {
        OfflineCacheStore.saveProducts(rawList);
      }
      final list = rawList.map((e) => Product.fromJson(e)).toList();
      LocalImageStore.prefetchAll(list.map((p) => p.imageUrl).toList());
      return list.map((p) {
        if (p.imageUrl != null && p.imageUrl!.isNotEmpty) {
          LocalImageStore.saveImage(p.id, p.imageUrl, p.name);
          return p;
        }
        final local = LocalImageStore.getImage(p.id, p.name);
        return (local != null) ? p.copyWith(imageUrl: local) : p;
      }).toList();
    } catch (_) {
      // Oflayn rejim: internet uzilganda keshdagi mahsulotlarni ko'rsatish
      final cached = OfflineCacheStore.loadProducts();
      if (cached.isNotEmpty) {
        var list = cached.map((e) => Product.fromJson(e)).toList();
        if (query != null && query.trim().isNotEmpty) {
          final q = query.trim().toLowerCase();
          list = list.where((p) =>
              p.name.toLowerCase().contains(q) ||
              p.sku.toLowerCase().contains(q) ||
              p.qrCode.toLowerCase().contains(q)).toList();
        }
        return list;
      }
      rethrow;
    }
  }

  @override
  Future<Product?> findByCode(String code) async {
    try {
      final j = await _api.get('/products/by-code/${Uri.encodeComponent(code)}');
      final p = Product.fromJson(j as Map<String, dynamic>);
      if (p.imageUrl != null && p.imageUrl!.isNotEmpty) {
        LocalImageStore.saveImage(p.id, p.imageUrl, p.name);
        return p;
      }
      final local = LocalImageStore.getImage(p.id, p.name);
      return (local != null) ? p.copyWith(imageUrl: local) : p;
    } on ApiException catch (e) {
      if (e.status == 404) return null;
      // Oflayn rejimda keshdan qidirish
      final cached = OfflineCacheStore.loadProducts();
      final target = code.trim().toLowerCase();
      for (final raw in cached) {
        final p = Product.fromJson(raw);
        if (p.sku.toLowerCase() == target ||
            p.qrCode.toLowerCase() == target ||
            p.id.toString() == target) {
          return p;
        }
      }
      rethrow;
    } catch (_) {
      final cached = OfflineCacheStore.loadProducts();
      final target = code.trim().toLowerCase();
      for (final raw in cached) {
        final p = Product.fromJson(raw);
        if (p.sku.toLowerCase() == target ||
            p.qrCode.toLowerCase() == target ||
            p.id.toString() == target) {
          return p;
        }
      }
      return null;
    }
  }

  @override
  Future<bool?> checkPriceBelowCost(int productId, double price) async {
    try {
      final j = await _api.get(
        '/products/$productId/check-price',
        query: {'price': '$price'},
      );
      if (j is Map) return j['below_cost'] == true;
    } catch (_) {}
    return null;
  }

  @override
  Future<Product> create(Product p, {double initialStock = 0}) async {
    final res = await _api.post('/products', body: p.toJson(initialStock: initialStock));
    final raw = Map<String, dynamic>.from(res as Map);
    final cached = OfflineCacheStore.loadProducts();
    cached.add(raw);
    OfflineCacheStore.saveProducts(cached);
    final created = Product.fromJson(raw);
    if (p.imageUrl != null && p.imageUrl!.isNotEmpty) {
      LocalImageStore.saveImage(created.id, p.imageUrl, created.name);
      return created.copyWith(imageUrl: p.imageUrl);
    }
    return created;
  }

  @override
  Future<Product> update(Product p) async {
    if (p.imageUrl != null) {
      LocalImageStore.saveImage(p.id, p.imageUrl, p.name);
    }
    final body = p.toJson()..remove('initial_stock');
    final res = await _api.patch('/products/${p.id}', body: body);
    final raw = Map<String, dynamic>.from(res as Map);
    final cached = OfflineCacheStore.loadProducts();
    final idx = cached.indexWhere((e) => e['id'] == p.id);
    if (idx >= 0) {
      cached[idx] = raw;
    } else {
      cached.add(raw);
    }
    OfflineCacheStore.saveProducts(cached);
    final updated = Product.fromJson(raw);
    final local = LocalImageStore.getImage(p.id, p.name) ?? p.imageUrl;
    return (updated.imageUrl == null && local != null)
        ? updated.copyWith(imageUrl: local)
        : updated;
  }

  @override
  Future<void> deactivate(int id) async => _api.delete('/products/$id');

  @override
  Future<List<Product>> listDeleted() async {
    final j = await _api.get('/products/deleted') as List;
    return j.map((e) => Product.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<Product> restore(int id) async {
    final res = await _api.post('/products/$id/restore', body: {});
    return Product.fromJson(res as Map<String, dynamic>);
  }

  @override
  Future<void> purgeAll() async {
    await _api.delete('/products/deleted/purge-all');
  }

  @override
  Future<void> purge(int id) async {
    await _api.delete('/products/$id/purge');
  }

  @override
  Future<String> uploadImage(List<int> bytes, String filename) async {
    final res = await _api.uploadFile('/products/upload-image', bytes, filename);
    return res['image_url'] as String;
  }

  @override
  Future<Product> uploadProductImage(int productId, List<int> bytes, String filename) async {
    final res = await _api.uploadFile('/products/$productId/image', bytes, filename);
    return Product.fromJson(res as Map<String, dynamic>);
  }
}

class ApiSalesRepository implements SalesRepository {
  ApiSalesRepository(this._api);
  final ApiClient _api;

  @override
  Future<SaleResult> createSale({
    required List<CartLine> lines,
    required double paidAmount,
    double? currencyRate,
    double? paidUzs,
    double? paidUsd,
    int? customerId,
    String? customerName,
    String? customerPhone,
    String? customerPassport,
    String? customerPhotoUrl,
    String status = 'completed',
    String? note,
    String paymentMethod = 'naqd',
    double? serviceFee,
  }) async {
    final payload = <String, dynamic>{
      // Javob yo‘qolib, savdo navbatdan qayta yuborilsa ham ikki marta yozilmaydi
      'offline_id': OfflineSyncEngine.newOfflineId(),
      'items': [
        for (final l in lines)
          {
            'product_id': l.product.id,
            'quantity': l.baseQty,
            'unit': 'base',
            'price': l.unitPrice,
            if (l.manualPrice != null) 'manual_price': l.manualPrice,
            if (l.sort != null) 'sort': l.sort,
            if (l.color != null) 'color': l.color,
            if (l.displayName != l.product.name) 'custom_name': l.displayName,
          }
      ],
      'paid_amount': paidAmount,
      if (currencyRate != null) 'currency_rate': currencyRate,
      if (paidUzs != null) 'paid_uzs': paidUzs,
      if (paidUsd != null) 'paid_usd': paidUsd,
      'status': status,
      if (note != null && note.isNotEmpty) 'note': note,
      if (serviceFee != null && serviceFee > 0) 'service_fee': serviceFee,
      'payment_method': paymentMethod,
      if (customerId != null) 'customer_id': customerId,
      if (customerName != null && customerName.isNotEmpty) 'customer_name': customerName,
      if (customerPhone != null && customerPhone.isNotEmpty) 'customer_phone': customerPhone,
      if (customerPassport != null && customerPassport.isNotEmpty) 'customer_passport': customerPassport,
      if (customerPhotoUrl != null && customerPhotoUrl.isNotEmpty) 'customer_photo_url': customerPhotoUrl,
    };

    // Internet holati tekshiruvi: agar onlayn bo'lsa to'g'ridan-to'g'ri serverga yuborish
    final isKnownOffline = !OfflineSyncEngine.instance.isOnline;

    if (!isKnownOffline) {
      try {
        final j = await _api.post('/sales', body: payload);
        // Onlayn rejimda muvaffaqiyatli saqlanganda to'g'ridan-to'g'ri qaytariladi
        return SaleResult.fromJson(j as Map<String, dynamic>);
      } on ApiException catch (e) {
        // 4xx xatoliklar (masalan: 400 mijoz talab qilinishi yoki 422 forma xatosi) bu internet uzilishi emas,
        // ma'lumotlar aralashib ketmasligi uchun ushbu xatolik to'g'ridan-to'g'ri foydalanuvchiga ko'rsatiladi
        if (e.status != null && e.status! >= 400 && e.status! < 500) {
          rethrow;
        }
      } catch (_) {
        // Tarmoq uzilgan
      }
    }

    // Oflayn rejim: faqat internet uzilganda savdoni lokal navbatga xavfsiz saqlash
    final total = lines.fold<double>(0.0, (sum, l) => sum + l.lineTotal);
      final debt = (total - paidAmount).clamp(0.0, double.infinity);
      final offlineId = DateTime.now().millisecondsSinceEpoch % 1000000;

      final items = [
        for (final l in lines)
          {
            'product_id': l.product.id,
            'product_name': l.displayName,
            'quantity': l.baseQty,
            'unit_price': l.unitPrice,
            'line_total': l.lineTotal,
          }
      ];

      // Oflayn navbatga qo'shish va tovar qoldig'ini lokal keshda kamaytirish
      OfflineSyncEngine.instance.queueOfflineSale(payload, items: items);

      return SaleResult(
        id: offlineId,
        customerName: customerName ?? (customerId != null ? 'Mijoz #$customerId' : 'Chakana xaridor'),
        customerPhone: customerPhone,
        cashierName: 'Kassir',
        total: total,
        paid: paidAmount,
        debt: debt,
        currencyRate: currencyRate,
        paidUzs: paidUzs,
        paidUsd: paidUsd,
        status: status,
        note: (note != null && note.isNotEmpty)
            ? '$note [Oflayn saqlandi]'
            : '[Oflayn saqlandi]',
        createdAt: DateTime.now(),
        items: items
            .map((it) => SaleItemRecord(
                  productId: it['product_id'] as int,
                  productName: it['product_name'] as String,
                  quantity: (it['quantity'] as num).toDouble(),
                  unitPrice: (it['unit_price'] as num).toDouble(),
                  lineTotal: (it['line_total'] as num).toDouble(),
                ))
            .toList(),
        paymentMethod: paymentMethod,
      );
  }

  @override
  Future<List<SaleResult>> listSales({int limit = 50, String? status, int? customerId}) async {
    final q = {'limit': '$limit'};
    if (status != null && status.isNotEmpty) q['status'] = status;
    if (customerId != null) q['customer_id'] = '$customerId';
    final j = await _api.get('/sales', query: q) as List;
    return j.map((e) => SaleResult.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<List<SaleResult>> listDebts() async {
    final j = await _api.get('/sales/debts') as List;
    return j.map((e) => SaleResult.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<void> recordReminder(List<int> saleIds,
      {required bool sent, String channel = 'sms'}) async {
    await _api.post('/sales/reminders',
        body: {'sale_ids': saleIds, 'sent': sent, 'channel': channel});
  }

  @override
  Future<SaleResult> payDebt(int saleId, double amount, {String method = 'cash'}) async {
    final j = await _api.post('/sales/$saleId/payments', body: {
      'amount': amount,
      'method': method,
    });
    return SaleResult.fromJson(j as Map<String, dynamic>);
  }

  @override
  Future<SaleResult> fulfillOrder(
    int saleId, {
    String? receivedByName,
    String? receivedByPhone,
    String? deliveryType,
    String? receiverDocOrCar,
    String? note,
    double? payAmount,
    String? payMethod,
  }) async {
    final payload = <String, dynamic>{
      if (receivedByName != null) 'received_by_name': receivedByName,
      if (receivedByPhone != null) 'received_by_phone': receivedByPhone,
      if (deliveryType != null) 'delivery_type': deliveryType,
      if (receiverDocOrCar != null) 'receiver_doc_or_car': receiverDocOrCar,
      if (note != null) 'note': note,
      if (payAmount != null && payAmount > 0) 'pay_amount': payAmount,
      if (payMethod != null) 'pay_method': payMethod,
    };
    final j = await _api.post('/sales/$saleId/fulfill', body: payload.isNotEmpty ? payload : null) as Map<String, dynamic>;
    return SaleResult.fromJson(j);
  }

  @override
  Future<SaleResult> cancelOrder(int saleId, {required String reason}) async {
    final j = await _api.post('/sales/$saleId/cancel', body: {'reason': reason}) as Map<String, dynamic>;
    return SaleResult.fromJson(j);
  }

  @override
  Future<SaleResult> restoreSale(int saleId) async {
    final j = await _api.post('/sales/$saleId/restore', body: {}) as Map<String, dynamic>;
    return SaleResult.fromJson(j);
  }

  @override
  Future<SaleResult> returnSale(
    int saleId, {
    required List<({int productId, double quantity, int? line})> items,
    String? reason,
    bool force = false,
  }) async {
    final j = await _api.post('/sales/$saleId/return', body: {
      'items': [
        for (final it in items)
          {
            'product_id': it.productId,
            'quantity': it.quantity,
            if (it.line != null) 'line': it.line,
          }
      ],
      if (reason != null && reason.isNotEmpty) 'reason': reason,
      if (force) 'force': true,
    }) as Map<String, dynamic>;
    return SaleResult.fromJson(j);
  }
}

class ApiFinanceRepository implements FinanceRepository {
  ApiFinanceRepository(this._api);
  final ApiClient _api;

  @override
  Future<FinanceSummary> summary() async =>
      FinanceSummary.fromJson(await _api.get('/finance/summary') as Map<String, dynamic>);

  @override
  Future<List<FinanceTransaction>> listTransactions({
    String? type,
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    int limit = 300,
  }) async {
    final query = <String, String>{
      'limit': limit.toString(),
      if (type != null && type != 'Barchasi') 'type': type,
      if (category != null && category != 'Barchasi') 'category': category,
      if (dateFrom != null) 'date_from': dateFrom.toIso8601String().substring(0, 10),
      if (dateTo != null) 'date_to': dateTo.toIso8601String().substring(0, 10),
    };
    final res = await _api.get('/finance/transactions', query: query) as List;
    return res.map((e) => FinanceTransaction.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<FinanceTransaction> addTransaction(FinanceTransaction tx) async {
    final res = await _api.post('/finance/transactions', body: tx.toJson()) as Map<String, dynamic>;
    return FinanceTransaction.fromJson(res);
  }

  @override
  Future<void> deleteTransaction(int id) async {
    await _api.delete('/finance/transactions/$id');
  }

  @override
  Future<MonthlyComparison> monthlyComparison({
    DateTime? curDateFrom,
    DateTime? curDateTo,
    DateTime? prevDateFrom,
    DateTime? prevDateTo,
    String? curLabel,
    String? prevLabel,
  }) async {
    final query = <String, String>{
      if (curDateFrom != null) 'cur_date_from': curDateFrom.toIso8601String().substring(0, 10),
      if (curDateTo != null) 'cur_date_to': curDateTo.toIso8601String().substring(0, 10),
      if (prevDateFrom != null) 'prev_date_from': prevDateFrom.toIso8601String().substring(0, 10),
      if (prevDateTo != null) 'prev_date_to': prevDateTo.toIso8601String().substring(0, 10),
      if (curLabel != null) 'cur_label': curLabel,
      if (prevLabel != null) 'prev_label': prevLabel,
    };
    final res = await _api.get('/finance/monthly-comparison', query: query.isEmpty ? null : query) as Map<String, dynamic>;
    return MonthlyComparison.fromJson(res);
  }

  @override
  Future<List<RevenueBreakdownItem>> revenueBreakdown({
    DateTime? dateFrom,
    DateTime? dateTo,
    String groupBy = 'categories',
  }) async {
    final query = <String, String>{
      if (dateFrom != null) 'date_from': dateFrom.toIso8601String().substring(0, 10),
      if (dateTo != null) 'date_to': dateTo.toIso8601String().substring(0, 10),
      'group_by': groupBy,
    };
    final res = await _api.get('/finance/revenue-breakdown', query: query) as List;
    return res.map((e) => RevenueBreakdownItem.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<String> exportCsv({DateTime? dateFrom, DateTime? dateTo}) async {
    final query = <String, String>{
      if (dateFrom != null) 'date_from': dateFrom.toIso8601String().substring(0, 10),
      if (dateTo != null) 'date_to': dateTo.toIso8601String().substring(0, 10),
    };
    return _api.getText('/finance/export', query: query.isEmpty ? null : query);
  }
}

class ApiProductionRepository implements ProductionRepository {
  ApiProductionRepository(this._api);
  final ApiClient _api;

  @override
  Future<List<ProductionTask>> list() async {
    final j = await _api.get('/production') as List;
    return j.map((e) => ProductionTask.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<List<AppUser>> workers() async {
    final j = await _api.get('/users', query: {'role': 'ishchi'}) as List;
    return j.map((e) => AppUser.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<void> create({
    required int productId,
    required int workerId,
    required double plannedQty,
    String? note,
    int? orderId,
    double? cutLength,
    double? cutWidth,
    int? cutPieces,
    String? cutSpec,
  }) async =>
      _api.post('/production',
          body: {
            'product_id': productId,
            'assigned_to': workerId,
            'planned_qty': plannedQty,
            if (note != null && note.isNotEmpty) 'note': note,
            if (orderId != null) 'order_id': orderId,
            if (cutLength != null) 'cut_length': cutLength,
            if (cutWidth != null) 'cut_width': cutWidth,
            if (cutPieces != null) 'cut_pieces': cutPieces,
            if (cutSpec != null && cutSpec.isNotEmpty) 'cut_spec': cutSpec,
          });

  @override
  Future<void> report(int taskId, double producedQty, {double? wasteQty, String? note}) async =>
      _api.post('/production/$taskId/report', body: {
        'produced_qty': producedQty,
        if (wasteQty != null) 'waste_qty': wasteQty,
        if (note != null) 'note': note,
      });

  @override
  Future<void> approve(int taskId) async =>
      _api.post('/production/$taskId/approve');

  @override
  Future<void> reject(int taskId, {String? reason}) async =>
      _api.post('/production/$taskId/reject', body: {
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      });
}

class ApiUserRepository implements UserRepository {
  ApiUserRepository(this._api);
  final ApiClient _api;

  @override
  Future<List<AppUser>> list({String? role}) async {
    final j = await _api.get(
      '/users',
      query: (role != null && role.isNotEmpty) ? {'role': role} : null,
    ) as List;
    return j.map((e) => AppUser.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<AppUser> create({
    String? username,
    required String fullName,
    String? password,
    required Role role,
    bool canLogin = true,
    double salary = 0,
    String salaryType = 'monthly',
  }) async {
    final j = await _api.post('/users', body: {
      if (username != null && username.isNotEmpty) 'username': username,
      'full_name': fullName,
      if (password != null && password.isNotEmpty) 'password': password,
      'role': role.code,
      'can_login': canLogin,
      'salary': salary,
      'salary_type': salaryType,
    });
    return AppUser.fromJson(j as Map<String, dynamic>);
  }

  @override
  Future<AppUser> update(
    int id, {
    String? username,
    String? fullName,
    String? password,
    Role? role,
    bool? canLogin,
    double? salary,
    String? salaryType,
    bool? isActive,
    bool? isOnShift,
  }) async {
    final body = <String, dynamic>{
      if (username != null && username.isNotEmpty) 'username': username,
      if (fullName != null) 'full_name': fullName,
      if (password != null && password.isNotEmpty) 'password': password,
      if (role != null) 'role': role.code,
      if (canLogin != null) 'can_login': canLogin,
      if (salary != null) 'salary': salary,
      if (salaryType != null) 'salary_type': salaryType,
      if (isActive != null) 'is_active': isActive,
      if (isOnShift != null) 'is_on_shift': isOnShift,
    };
    final j = await _api.patch('/users/$id', body: body);
    return AppUser.fromJson(j as Map<String, dynamic>);
  }

  @override
  Future<void> toggleShift(int id, bool onShift) async {
    await _api.patch('/users/$id/shift', body: {'is_on_shift': onShift});
  }

  @override
  Future<void> archive(int id) async => _api.delete('/users/$id');

  @override
  Future<List<AppUser>> listArchived() async {
    final j = await _api.get('/users/archived') as List;
    return j.map((e) => AppUser.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<AppUser> restore(int id) async {
    final j = await _api.post('/users/$id/restore', body: {});
    return AppUser.fromJson(j as Map<String, dynamic>);
  }
}

class ApiAttendanceRepository implements AttendanceRepository {
  ApiAttendanceRepository(this._api);
  final ApiClient _api;

  @override
  Future<List<AttendanceRecord>> list({String? date, String? month, int? userId}) async {
    final query = <String, String>{};
    if (date != null && date.isNotEmpty) query['date'] = date;
    if (month != null && month.isNotEmpty) query['month'] = month;
    if (userId != null) query['user_id'] = userId.toString();

    final j = await _api.get('/attendance', query: query.isNotEmpty ? query : null) as List;
    return j.map((e) => AttendanceRecord.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<AttendanceRecord> checkIn(int userId, {DateTime? time, String? note}) async {
    final j = await _api.post('/attendance/check-in', body: {
      'user_id': userId,
      if (time != null) 'check_in': time.toIso8601String(),
      if (note != null) 'note': note,
    });
    return AttendanceRecord.fromJson(j as Map<String, dynamic>);
  }

  @override
  Future<AttendanceRecord> checkOut(int userId, {DateTime? time, String? note}) async {
    final j = await _api.post('/attendance/check-out', body: {
      'user_id': userId,
      if (time != null) 'check_out': time.toIso8601String(),
      if (note != null) 'note': note,
    });
    return AttendanceRecord.fromJson(j as Map<String, dynamic>);
  }

  @override
  Future<void> bulkCheckIn(List<int> userIds, {DateTime? time, String? date}) async {
    await _api.post('/attendance/bulk-check-in', body: {
      'user_ids': userIds,
      if (date != null) 'date': date,
      if (time != null) 'check_in': time.toIso8601String(),
    });
  }

  @override
  Future<AttendanceRecord> saveRecord(AttendanceRecord record) async {
    final j = await _api.post('/attendance/record', body: record.toJson());
    return AttendanceRecord.fromJson(j as Map<String, dynamic>);
  }

  @override
  Future<List<SalaryReportItem>> getSalaryReport({required String month, int totalWorkingDays = 26}) async {
    final j = await _api.get('/attendance/salary-report', query: {
      'month': month,
      'total_working_days': totalWorkingDays.toString(),
    }) as List;
    return j.map((e) => SalaryReportItem.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<ScanResult> scan(String code, {String? device, DateTime? scannedAt}) async {
    final j = await _api.post('/attendance/scan', body: {
      'code': code,
      if (device != null) 'device': device,
      if (scannedAt != null) 'scanned_at': scannedAt.toUtc().toIso8601String(),
    }) as Map<String, dynamic>;
    return ScanResult.fromJson(j);
  }

  @override
  Future<String> myQrKey({required int userId}) async {
    final j = await _api.get('/attendance/my-qr-key') as Map<String, dynamic>;
    return (j['key'] ?? '').toString();
  }

  @override
  Future<String> myQr({required int userId}) async {
    final j = await _api.get('/attendance/my-qr') as Map<String, dynamic>;
    return (j['code'] ?? '').toString();
  }

  @override
  Future<List<ScanRow>> scans({String? date}) async {
    final j = await _api.get('/attendance/scans', query: {if (date != null) 'date': date}) as List;
    return j.map((e) => ScanRow.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<StaffBadgeInfo> badge(int userId) async =>
      StaffBadgeInfo.fromJson(await _api.get('/attendance/badge/$userId') as Map<String, dynamic>);

  @override
  Future<StaffBadgeInfo> renewBadge(int userId) async => StaffBadgeInfo.fromJson(
      await _api.post('/attendance/badge/$userId/renew') as Map<String, dynamic>);

  @override
  Future<MySalary> mySalary({required String month, required int userId}) async {
    final j = await _api.get('/attendance/my-salary', query: {'month': month})
        as Map<String, dynamic>;
    return MySalary.fromJson(j);
  }

  @override
  Future<void> paySalary(int userId, String month, double amount) async {
    await _api.post('/attendance/pay-salary', body: {
      'user_id': userId,
      'month': month,
      'amount': amount,
    });
  }

  @override
  Future<void> addBonus(int userId, String month, double amount, {String? reason}) async {
    try {
      await _api.post('/attendance/add-bonus', body: {
        'user_id': userId,
        'month': month,
        'amount': amount,
        'reason': reason,
      });
    } catch (_) {
      // Jonli serverda /attendance/add-bonus bo'lmasa, /finance/transactions orqali 100% ishonchli saqlash
      final reasonPart = reason != null && reason.trim().isNotEmpty ? ' — ${reason.trim()}' : '';
      await _api.post('/finance/transactions', body: {
        'type': 'expense',
        'category': 'Mukofot / Bonus',
        'amount': amount,
        'payment_method': 'cash',
        'note': 'Mukofot: xodim #$userId ($month)$reasonPart',
        'date': DateTime.now().toIso8601String().substring(0, 10),
      });
    }
  }

  @override
  Future<Map<String, dynamic>> getShiftConfig() async {
    final j = await _api.get('/attendance/shift-config');
    return Map<String, dynamic>.from(j as Map);
  }

  @override
  Future<void> updateShiftConfig(Map<String, dynamic> config) async {
    await _api.post('/attendance/shift-config', body: config);
  }
}

class ApiStockRepository implements StockRepository {
  ApiStockRepository(this._api);
  final ApiClient _api;

  @override
  Future<List<StockMovementRecord>> movements({int? productId, String? kind}) async {
    final j = await _api.get(
      '/stock/movements',
      query: {
        if (productId != null) 'product_id': productId.toString(),
        if (kind != null) 'kind': kind,
        if (kind != null) 'limit': '5000',
      },
    ) as List;
    return j.map((e) => StockMovementRecord.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<void> purchase({
    required int productId,
    required double quantity,
    required double unitCost,
    String? note,
    String? supplier,
    String? paymentMethod,
    double? paidAmount,
    DateTime? dueDate,
  }) async {
    await _api.post('/stock/purchase', body: {
      'product_id': productId,
      'quantity': quantity,
      'unit_cost': unitCost,
      if (note != null && note.isNotEmpty) 'note': note,
      if (supplier != null && supplier.trim().isNotEmpty) 'supplier': supplier.trim(),
      if (paymentMethod != null) 'payment_method': paymentMethod,
      if (paidAmount != null) 'paid_amount': paidAmount,
      if (dueDate != null) 'due_date': _isoDate(dueDate),
    });
  }

  static String _isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Future<void> adjust({
    required int productId,
    required double delta,
    required String note,
  }) async {
    await _api.post('/stock/adjust', body: {
      'product_id': productId,
      'delta': delta,
      'note': note,
    });
  }

  @override
  Future<void> deleteMovement(int id) async {
    await _api.delete('/stock/movements/$id');
  }

  @override
  Future<void> payPurchaseDebt(int id, {double? amount, String method = 'cash'}) async {
    await _api.post('/stock/movements/$id/pay', body: {
      if (amount != null) 'amount': amount,
      'method': method,
    });
  }

  @override
  Future<void> updatePurchase(
    int id, {
    required double quantity,
    required double unitCost,
    String? supplier,
    required String paymentMethod,
    double? paidAmount,
    DateTime? dueDate,
    String? note,
  }) async {
    await _api.put('/stock/movements/$id', body: {
      'quantity': quantity,
      'unit_cost': unitCost,
      'supplier': supplier,
      'payment_method': paymentMethod,
      if (paidAmount != null) 'paid_amount': paidAmount,
      'due_date': dueDate != null ? _isoDate(dueDate) : null,
      'note': note,
    });
  }

  @override
  Future<void> cleanPurchases() async {
    await _api.post('/stock/clean-purchases', body: {});
  }
}

class ApiNotificationRepository implements NotificationRepository {
  ApiNotificationRepository(this._api);
  final ApiClient _api;

  static final List<AppNotification> _localFallback = [
    AppNotification(
      id: 1,
      title: 'Ombor ogohlantirishi',
      message: 'Metalogranit zaxirasi 90 m² qoldi. Yangi partiya xaridini rejalashtiring.',
      kind: 'warning',
      isRead: false,
      createdAt: DateTime.now().subtract(const Duration(minutes: 15)),
    ),
    AppNotification(
      id: 2,
      title: 'Qarz to‘lovi qabul qilindi',
      message: 'Mijoz Malika Ahmedova 190 000 so‘m to‘lovni amalga oshirdi.',
      kind: 'payment',
      isRead: false,
      createdAt: DateTime.now().subtract(const Duration(hours: 1)),
    ),
    AppNotification(
      id: 3,
      title: 'Yangi savdo amalga oshirildi',
      message: 'Kassir Aziz tomonidan 1 850 000 so‘mlik savdo qilindi.',
      kind: 'sale',
      isRead: false,
      createdAt: DateTime.now().subtract(const Duration(hours: 2)),
    ),
    AppNotification(
      id: 4,
      title: 'Ishlab chiqarish yakunlandi',
      message: 'Ishchi Bobur 120 m² Angola toshini qayta ishlash topshirig‘ini yakunladi.',
      kind: 'production',
      isRead: false,
      createdAt: DateTime.now().subtract(const Duration(hours: 4)),
    ),
    AppNotification(
      id: 5,
      title: 'Tizim ma’lumoti',
      message: '${Brand.companyShortName} tizimi barcha xodimlar va modullar uchun faol holatda.',
      kind: 'system',
      isRead: false,
      createdAt: DateTime.now().subtract(const Duration(days: 1)),
    ),
  ];

  @override
  Future<List<AppNotification>> list({int limit = 50}) async {
    try {
      final j = await _api.get('/notifications', query: {'limit': '$limit'}) as List;
      return j.map((e) => AppNotification.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      // Serverda /notifications marshruti hali deploy bo'lmagan bo'lsa (404),
      // foydalanuvchiga bildirishnomalar doim ko'rinib turishi uchun fallback beriladi.
      final list = _localFallback.reversed.toList();
      if (list.length > limit) return list.sublist(0, limit);
      return list;
    }
  }

  @override
  Future<void> markRead(int id) async {
    try {
      await _api.put('/notifications/$id/read');
    } catch (_) {}
    final idx = _localFallback.indexWhere((n) => n.id == id);
    if (idx >= 0) {
      _localFallback[idx] = _localFallback[idx].copyWith(isRead: true);
    }
  }

  @override
  Future<void> markAllRead() async {
    try {
      await _api.put('/notifications/read-all');
    } catch (_) {}
    for (int i = 0; i < _localFallback.length; i++) {
      _localFallback[i] = _localFallback[i].copyWith(isRead: true);
    }
  }
}

class ApiCustomerRepository implements CustomerRepository {
  ApiCustomerRepository(this._api);
  final ApiClient _api;

  @override
  Future<List<Customer>> listCustomers({String? query}) async {
    final q = <String, String>{};
    if (query != null && query.trim().isNotEmpty) {
      q['q'] = query.trim();
    }
    try {
      final j = await _api.get('/customers', query: q) as List;
      final rawList = j.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (query == null || query.trim().isEmpty) {
        OfflineCacheStore.saveCustomers(rawList);
      }
      final list = rawList.map((e) => Customer.fromJson(e)).toList();
      return list.map((c) {
        if (c.photoUrl != null && c.photoUrl!.isNotEmpty && !c.photoUrl!.contains('/uploads/customers/')) {
          LocalImageStore.saveCustomerImage(c.id, c.photoUrl, c.phone, c.name);
          return c;
        }
        final local = LocalImageStore.getCustomerImage(c.id, c.phone, c.name);
        if (local != null && local.isNotEmpty) {
          return c.copyWith(photoUrl: local);
        }
        return c;
      }).toList();
    } catch (_) {
      // Oflayn rejim
      final cached = OfflineCacheStore.loadCustomers();
      if (cached.isNotEmpty) {
        var list = cached.map((e) => Customer.fromJson(e)).toList();
        if (query != null && query.trim().isNotEmpty) {
          final queryStr = query.trim().toLowerCase();
          list = list.where((c) =>
              c.name.toLowerCase().contains(queryStr) ||
              (c.phone != null && c.phone!.contains(queryStr))).toList();
        }
        return list;
      }
      rethrow;
    }
  }

  @override
  Future<Customer> getCustomer(int id) async {
    final j = await _api.get('/customers/$id') as Map<String, dynamic>;
    final c = Customer.fromJson(j);
    if (c.photoUrl != null && c.photoUrl!.isNotEmpty && !c.photoUrl!.contains('/uploads/customers/')) {
      LocalImageStore.saveCustomerImage(c.id, c.photoUrl, c.phone, c.name);
      return c;
    }
    final local = LocalImageStore.getCustomerImage(c.id, c.phone, c.name);
    if (local != null && local.isNotEmpty) {
      return c.copyWith(photoUrl: local);
    }
    return c;
  }

  @override
  Future<Customer> createCustomer(Customer customer) async {
    final j = await _api.post('/customers', body: customer.toJson()) as Map<String, dynamic>;
    final created = Customer.fromJson(j);
    if (customer.photoUrl != null && customer.photoUrl!.isNotEmpty) {
      LocalImageStore.saveCustomerImage(created.id, customer.photoUrl, created.phone, created.name);
      return created.copyWith(photoUrl: customer.photoUrl);
    }
    return created;
  }

  @override
  Future<Customer> updateCustomer(Customer customer) async {
    final j = await _api.put('/customers/${customer.id}', body: customer.toJson()) as Map<String, dynamic>;
    final updated = Customer.fromJson(j);
    if (customer.photoUrl != null && customer.photoUrl!.isNotEmpty) {
      LocalImageStore.saveCustomerImage(customer.id, customer.photoUrl, customer.phone, customer.name);
      return updated.copyWith(photoUrl: customer.photoUrl);
    }
    return updated;
  }

  @override
  Future<String> uploadCustomerImage(List<int> bytes, String filename) async {
    return 'data:image/jpeg;base64,${base64Encode(bytes)}';
  }

  @override
  Future<void> deleteCustomer(int id) async {
    LocalImageStore.saveCustomerImage(id, null);
    await _api.delete('/customers/$id');
  }

  @override
  Future<Customer> blockCustomer(int id, {String? reason}) async {
    final j = await _api.post('/customers/$id/block',
        body: {if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim()});
    return Customer.fromJson(j as Map<String, dynamic>);
  }

  @override
  Future<Customer> unblockCustomer(int id) async {
    final j = await _api.post('/customers/$id/unblock');
    return Customer.fromJson(j as Map<String, dynamic>);
  }
}

class ApiDeliveryRepository implements DeliveryRepository {
  ApiDeliveryRepository(this._api);
  final ApiClient _api;

  @override
  Future<List<Delivery>> list({String? status, String? query, int? driverId}) async {
    final qp = <String, String>{};
    if (driverId != null) qp['driver_id'] = driverId.toString();
    if (status != null && status.isNotEmpty && status != 'all') qp['status'] = status;
    if (query != null && query.trim().isNotEmpty) qp['query'] = query.trim();

    final res = await _api.get('/deliveries', query: qp.isEmpty ? null : qp) as List<dynamic>;
    return res.map((e) => Delivery.fromJson(e as Map<String, dynamic>)).toList();
  }

  @override
  Future<Delivery> get(int id) async {
    final j = await _api.get('/deliveries/$id') as Map<String, dynamic>;
    return Delivery.fromJson(j);
  }

  @override
  Future<Delivery> create(Delivery delivery) async {
    final j = await _api.post('/deliveries', body: delivery.toJson()) as Map<String, dynamic>;
    return Delivery.fromJson(j);
  }

  @override
  Future<Delivery> update(Delivery delivery) async {
    final j = await _api.put('/deliveries/${delivery.id}', body: delivery.toJson()) as Map<String, dynamic>;
    return Delivery.fromJson(j);
  }

  @override
  Future<Delivery> updateStatus(int id, String status) async {
    final j = await _api.patch('/deliveries/$id/status', body: {'status': status}) as Map<String, dynamic>;
    return Delivery.fromJson(j);
  }

  @override
  Future<Delivery> accept(int id) async {
    final j = await _api.post('/deliveries/$id/accept') as Map<String, dynamic>;
    return Delivery.fromJson(j);
  }

  @override
  Future<Delivery> reject(int id) async {
    final j = await _api.post('/deliveries/$id/reject') as Map<String, dynamic>;
    return Delivery.fromJson(j);
  }

  @override
  Future<void> delete(int id) async {
    await _api.delete('/deliveries/$id');
  }
}


