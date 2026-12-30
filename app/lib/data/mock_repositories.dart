import 'dart:convert';

import '../core/format.dart';
import '../domain/models.dart';
import 'api_client.dart' show ApiException;
import 'local_image_store.dart';
import 'repositories.dart';

class MockSaleEntry {
  SaleResult result;
  final double cost;
  MockSaleEntry({required this.result, required this.cost});
}

/// Xotiradagi vaqtinchalik "baza". Ilova yopilganda tozalanadi.
/// Mock repository'lar bir xil MockStore'ni bo'lishadi, shuning uchun savdo qoldiqni
/// kamaytiradi, ishlab chiqarish qoldiqni oshiradi — xuddi haqiqiy backend kabi.
class MockStore {
  int nextProductId = 100;
  int nextId = 200;
  int nextUserId = 10;
  int nextAttendanceId = 100;
  final Map<String, double> paidSalaries =
      {}; // "userId_YYYY-MM" -> to'langan jami summa
  final Map<String, double> manualBonuses =
      {}; // "userId_YYYY-MM" -> berilgan mukofot (bonus) summasi

  final List<Product> products = [
    const Product(
        id: 1,
        name: 'Angola',
        category: 'Marmar',
        qrCode: 'STX-ANGOLA',
        unit: 'm2',
        donaM2: 0.25,
        price: 180000,
        costPrice: 120000,
        stock: 200,
        imageUrl:
            'https://images.unsplash.com/photo-1590381105924-c72589b9ef3f?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 2,
        name: 'Miramir',
        category: 'Marmar',
        qrCode: 'STX-MIRAMIR',
        unit: 'm2',
        donaM2: 0.25,
        price: 170000,
        costPrice: 110000,
        stock: 150,
        imageUrl:
            'https://images.unsplash.com/photo-1615529182904-14819c35db37?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 3,
        name: 'Tan Brown',
        category: 'Marmar',
        qrCode: 'STX-TANBROWN',
        unit: 'm2',
        donaM2: 0.25,
        price: 190000,
        costPrice: 130000,
        stock: 120,
        imageUrl:
            'https://images.unsplash.com/photo-1600585154526-990dced4db0d?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 4,
        name: 'Metalogranit 60x120',
        category: 'Kerama granit',
        qrCode: 'STX-METALOGRANIT',
        unit: 'm2',
        donaM2: 0.72,
        tileLength: 120,
        tileWidth: 60,
        boxPieces: 2,
        boxM2: 1.44,
        price: 150000,
        costPrice: 95000,
        stock: 80,
        imageUrl:
            'https://images.unsplash.com/photo-1584467735871-8e85353a8413?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 5,
        name: 'Kley Akfix',
        category: 'Qo‘shimcha',
        qrCode: 'STX-KLEY',
        unit: 'dona',
        price: 45000,
        costPrice: 30000,
        stock: 100,
        imageUrl:
            'https://images.unsplash.com/photo-1581092160607-ee22621dd758?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 6,
        name: 'Sim',
        category: 'Xomashyo',
        qrCode: 'STX-SIM',
        unit: 'm',
        price: 12000,
        costPrice: 7000,
        stock: 500,
        imageUrl:
            'https://images.unsplash.com/photo-1586528116311-ad8dd3c8310d?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 7,
        name: 'Disk Olmos',
        category: 'Qo‘shimcha',
        qrCode: 'STX-DISK',
        unit: 'dona',
        price: 250000,
        costPrice: 170000,
        stock: 30,
        imageUrl:
            'https://images.unsplash.com/photo-1572981779307-38b8cabb2407?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 8,
        name: 'Italiya Plita 60x60',
        category: 'Kafel',
        qrCode: 'STX-KAFEL',
        unit: 'm2',
        donaM2: 0.36,
        tileLength: 60,
        tileWidth: 60,
        boxPieces: 4,
        boxM2: 1.44,
        price: 135000,
        costPrice: 90000,
        stock: 95,
        imageUrl:
            'https://images.unsplash.com/photo-1584622650111-993a426fbf0a?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 9,
        name: 'Marmar Stol Ustligi',
        category: 'Tayyor mahsulot',
        qrCode: 'STX-TAYYOR-STOL',
        unit: 'dona',
        price: 1200000,
        costPrice: 750000,
        stock: 8,
        imageUrl:
            'https://images.unsplash.com/photo-1615529182904-14819c35db37?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 10,
        name: "Ko'k saroy",
        category: 'Marmar',
        sku: 'KS01',
        qrCode: 'STX-KOKSAROY',
        unit: 'm2',
        donaM2: 0.25,
        price: 160000,
        costPrice: 140000,
        stock: 875,
        imageUrl:
            'https://images.unsplash.com/photo-1590381105924-c72589b9ef3f?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 19,
        name: 'Razmer kesish (Metrda)',
        category: 'Xizmat',
        sku: 'SRV-CUT-M',
        qrCode: 'SRV-CUT-M',
        unit: 'metr',
        price: 15000,
        costPrice: 0,
        stock: 999999,
        imageUrl:
            'https://images.unsplash.com/photo-1504917599217-d4dc5ebe6122?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 24,
        name: 'Razmer kesish (Kvadratda)',
        category: 'Xizmat',
        sku: 'SRV-CUT-M2',
        qrCode: 'SRV-CUT-M2',
        unit: 'm2',
        price: 25000,
        costPrice: 0,
        stock: 999999,
        imageUrl:
            'https://images.unsplash.com/photo-1504917599217-d4dc5ebe6122?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 20,
        name: 'Faska ochish',
        category: 'Xizmat',
        sku: 'SRV-CHAMFER',
        qrCode: 'SRV-CHAMFER',
        unit: 'metr',
        price: 20000,
        costPrice: 0,
        stock: 999999,
        imageUrl:
            'https://images.unsplash.com/photo-1581092160607-ee22621dd758?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 21,
        name: 'Silliqlash (Marmar)',
        category: 'Xizmat',
        sku: 'SRV-POLISH-G',
        qrCode: 'SRV-POLISH-G',
        unit: 'metr',
        price: 30000,
        costPrice: 0,
        stock: 999999,
        imageUrl:
            'https://images.unsplash.com/photo-1581092335397-9583fe92d232?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 23,
        name: 'Silliqlash (Keramogranit)',
        category: 'Xizmat',
        sku: 'SRV-POLISH-C',
        qrCode: 'SRV-POLISH-C',
        unit: 'metr',
        price: 20000,
        costPrice: 0,
        stock: 999999,
        imageUrl:
            'https://images.unsplash.com/photo-1581092335397-9583fe92d232?w=600&auto=format&fit=crop&q=80'),
    const Product(
        id: 22,
        name: 'Chizish',
        category: 'Xizmat',
        sku: 'SRV-GROOVE',
        qrCode: 'SRV-GROOVE',
        unit: 'metr',
        price: 10000,
        costPrice: 0,
        stock: 999999,
        imageUrl:
            'https://images.unsplash.com/photo-1589939705384-5185137a7f0f?w=600&auto=format&fit=crop&q=80'),
  ];

  /// Faqat mock rejimi uchun test akkauntlari (haqiqiy backendda parollar xeshlangan).
  final Map<String, ({String password, AppUser user})> users = {
    'admin': (
      password: 'admin12345',
      user: const AppUser(
        id: 1,
        username: 'admin',
        fullName: 'Xo‘jayin',
        role: Role.admin,
        salary: 12000000,
        salaryType: 'monthly',
      ),
    ),
    'ishchi': (
      password: 'ishchi12345',
      user: const AppUser(
        id: 2,
        username: 'ishchi',
        fullName: 'Ishchi Bobur',
        role: Role.ishchi,
        salary: 4500000,
        salaryType: 'monthly',
      ),
    ),
    'kassir': (
      password: 'kassir12345',
      user: const AppUser(
        id: 3,
        username: 'kassir',
        fullName: 'Alisher Kassir',
        role: Role.kassir,
        salary: 5000000,
        salaryType: 'monthly',
      ),
    ),
    'boshqaruvchi': (
      password: 'boshqaruvchi123',
      user: const AppUser(
        id: 4,
        username: 'boshqaruvchi',
        fullName: 'Sardor Boshqaruvchi',
        role: Role.ishBoshqaruvchi,
        salary: 7000000,
        salaryType: 'monthly',
      ),
    ),
  };

  final List<AttendanceRecord> attendances = [];

  final List<MockSaleEntry> sales = [
    MockSaleEntry(
      result: SaleResult(
        id: 95,
        total: 1800000,
        paid: 1800000,
        debt: 0,
        customerId: 1,
        customerName: 'Sardor Qodirov',
        customerPhone: '+998 90 999 11 22',
        cashierName: 'Alisher (Kassir)',
        paymentMethod: 'cash',
        createdAt: DateTime.now().subtract(const Duration(days: 6)),
        items: const [
          SaleItemRecord(
              productId: 1,
              productName: 'Angola',
              quantity: 10,
              unitPrice: 180000,
              lineTotal: 1800000),
        ],
      ),
      cost: 1200000,
    ),
    MockSaleEntry(
      result: SaleResult(
        id: 96,
        total: 900000,
        paid: 900000,
        debt: 0,
        customerId: 2,
        customerName: 'Farhod Usta',
        customerPhone: '+998 91 888 22 33',
        cashierName: 'Alisher (Kassir)',
        paymentMethod: 'karta',
        createdAt: DateTime.now().subtract(const Duration(days: 4)),
        items: const [
          SaleItemRecord(
              productId: 5,
              productName: 'Kley',
              quantity: 20,
              unitPrice: 45000,
              lineTotal: 900000),
        ],
      ),
      cost: 600000,
    ),
    MockSaleEntry(
      result: SaleResult(
        id: 99,
        total: 850000,
        paid: 600000,
        debt: 250000,
        customerName: 'Akmal aka',
        customerPhone: '+998 90 123 45 67',
        createdAt: DateTime.now().subtract(const Duration(days: 1)),
        items: const [
          SaleItemRecord(
              productId: 2,
              productName: 'Miramir',
              quantity: 5,
              unitPrice: 170000,
              lineTotal: 850000),
        ],
      ),
      cost: 550000,
    ),
  ];

  final List<FinanceTransaction> financeTransactions = [
    FinanceTransaction(
      id: 1,
      type: 'income',
      category: 'Savdo tushumi',
      amount: 1900000,
      paymentMethod: 'cash',
      note: 'Buyurtma #100 (Sobirjon)',
      date: DateTime.now().subtract(const Duration(hours: 3)),
      createdByName: 'Kassa',
    ),
    FinanceTransaction(
      id: 2,
      type: 'expense',
      category: 'Transport / Yoqilg‘i',
      amount: 450000,
      paymentMethod: 'cash',
      note: 'Labo yoqilg‘i va xizmat',
      date: DateTime.now().subtract(const Duration(days: 1)),
      createdByName: 'Admin',
    ),
  ];

  final List<Customer> customers = [
    const Customer(
      id: 1,
      name: 'Sardor Qodirov',
      phone: '+998 90 999 11 22',
      passport: 'AB 1234567',
      totalSpent: 1800000,
      totalDebt: 0,
      salesCount: 1,
    ),
    const Customer(
      id: 2,
      name: 'Farhod Usta',
      phone: '+998 91 888 22 33',
      passport: 'AC 9876543',
      totalSpent: 900000,
      totalDebt: 0,
      salesCount: 1,
    ),
  ];

  final List<ProductionTask> tasks = [
    const ProductionTask(
      id: 1,
      productId: 1,
      productName: 'Angola',
      unit: 'm2',
      assignedTo: 2,
      workerName: 'Ishchi Bobur',
      planned: 120,
      produced: 85,
      status: 'open',
      orderId: 101,
      cutLength: 1.2,
      cutWidth: 0.6,
      cutPieces: 4,
      cutSpec: '120 sm × 60 sm',
      note: 'Oshxona stoli uchun to‘g‘ri burchakli kesish [silliqlash]',
    ),
  ];
  final List<StockMovementRecord> movements = [
    StockMovementRecord(
        id: 1,
        productId: 1,
        productName: 'Angola',
        qtyDelta: 200,
        kind: 'opening',
        note: 'Boshlang‘ich qoldiq',
        createdAt: DateTime.now().subtract(const Duration(days: 10))),
    StockMovementRecord(
        id: 2,
        productId: 2,
        productName: 'Miramir',
        qtyDelta: 150,
        kind: 'opening',
        note: 'Boshlang‘ich qoldiq',
        createdAt: DateTime.now().subtract(const Duration(days: 10))),
  ];
  final List<AppNotification> notifications = [];

  int nextDeliveryId = 10;
  final List<Delivery> deliveries = [
    Delivery(
      id: 1,
      saleId: 99,
      driverId: 5,
      vehicleNumber: '01 A 777 AA',
      vehicleModel: 'Labo',
      driverName: 'Farhod Haydovchi',
      driverPhone: '+998 90 123 45 67',
      recipientName: 'Akmal aka',
      recipientPhone: '+998 90 123 45 67',
      destinationAddress: 'Toshkent sh., Chilonzor 9-mavze, 14-uy',
      deliveryFee: 150000,
      feePayer: 'customer',
      status: 'on_the_way',
      dispatchTime: DateTime.now().subtract(const Duration(minutes: 40)),
      deliveredTime: null,
      note: 'Ehtiyotkorlik bilan yetkazilsin, marmar plitalar',
      createdAt: DateTime.now().subtract(const Duration(hours: 1)),
      items: const [
        DeliveryItem(
            id: 1,
            productId: 2,
            productName: 'Miramir Marmar',
            quantity: 5,
            unit: 'm2'),
        DeliveryItem(
            id: 2,
            productId: 5,
            productName: 'Kley Akfix',
            quantity: 2,
            unit: 'dona'),
      ],
    ),
    Delivery(
      id: 4,
      saleId: 101,
      driverId: 5,
      vehicleNumber: '01 A 777 AA',
      vehicleModel: 'Labo',
      driverName: 'Farhod Haydovchi',
      driverPhone: '+998 90 123 45 67',
      recipientName: 'Valijon Usta',
      recipientPhone: '+998 93 505 40 30',
      destinationAddress: 'Toshkent sh., Yunusobod 12-mavze, 5-uy',
      deliveryFee: 120000,
      feePayer: 'customer',
      status: 'loading',
      dispatchTime: null,
      deliveredTime: null,
      note: 'Darvoza oldiga borganda telefon qiling',
      createdAt: DateTime.now().subtract(const Duration(minutes: 15)),
      items: const [
        DeliveryItem(
            id: 6,
            productId: 1,
            productName: 'Volga Blue Granit',
            quantity: 8,
            unit: 'm2'),
      ],
    ),
    Delivery(
      id: 2,
      saleId: 100,
      driverId: 8,
      vehicleNumber: '10 820 BBA',
      vehicleModel: 'Gazel',
      driverName: 'Ulug‘bek Haydovchi',
      driverPhone: '+998 97 765 43 21',
      recipientName: 'Sobirjon',
      recipientPhone: '+998 99 555 12 34',
      destinationAddress: 'Samarqand darvoza, Qurilish obyekti',
      deliveryFee: 250000,
      feePayer: 'store',
      status: 'loading',
      dispatchTime: null,
      deliveredTime: null,
      note: 'Yuk ortilmoqda, tushlikdan keyin jo‘natiladi',
      createdAt: DateTime.now().subtract(const Duration(hours: 2)),
      items: const [
        DeliveryItem(
            id: 3,
            productId: 3,
            productName: 'Tan Brown Granit',
            quantity: 10,
            unit: 'm2'),
      ],
    ),
    Delivery(
      id: 3,
      saleId: 98,
      driverId: 9,
      vehicleNumber: '01 543 ZZA',
      vehicleModel: 'Isuzu',
      driverName: 'Jasur Haydovchi',
      driverPhone: '+998 93 333 22 11',
      recipientName: 'Botir Qurilish',
      recipientPhone: '+998 94 666 44 55',
      destinationAddress: 'Yunusobod 4-mavze',
      deliveryFee: 300000,
      feePayer: 'customer',
      status: 'delivered',
      dispatchTime: DateTime.now().subtract(const Duration(hours: 5)),
      deliveredTime: DateTime.now().subtract(const Duration(hours: 3)),
      note: 'Muvaffaqiyatli topshirildi',
      createdAt: DateTime.now().subtract(const Duration(hours: 6)),
      items: const [
        DeliveryItem(
            id: 4,
            productId: 7,
            productName: 'Disk Olmos',
            quantity: 2,
            unit: 'dona'),
        DeliveryItem(
            id: 5, productId: 6, productName: 'Sim', quantity: 1, unit: 'm'),
      ],
    ),
  ];

  int indexOf(int productId) => products.indexWhere((p) => p.id == productId);

  void setStock(int productId, double newStock) {
    final i = indexOf(productId);
    if (i < 0) return;
    final p = products[i];
    products[i] = Product(
      id: p.id,
      name: p.name,
      sku: p.sku,
      qrCode: p.qrCode,
      unit: p.unit,
      donaM2: p.donaM2,
      price: p.price,
      costPrice: p.costPrice,
      stock: newStock,
    );
  }
}

class MockAuthRepository implements AuthRepository {
  MockAuthRepository(this._s);
  final MockStore _s;
  AppUser? _activeUser;
  void Function(String? message)? _onUnauthorized;

  @override
  set onUnauthorized(void Function(String? message)? cb) {
    _onUnauthorized = cb;
  }

  @override
  Future<AppUser> login(String username, String password, [Role? role]) async {
    final rec = _s.users[username.trim()];
    if (rec == null) throw ApiException('Login yoki parol noto‘g‘ri', 401);
    if (!rec.user.isActive || !rec.user.canLogin || rec.user.isArchived) {
      throw ApiException('Hisobingiz bloklangan yoki faol emas', 401);
    }
    if (!rec.user.canLogin) {
      throw ApiException(
          'Ushbu xodim uchun dasturga kirish huquqi berilmagan', 403);
    }
    final isMatch = rec.password == password ||
        (username.trim() == 'admin' &&
            (password == 'admin12345' || password == 'admin123'));
    if (!isMatch) throw ApiException('Login yoki parol noto‘g‘ri', 401);
    if (role != null && rec.user.role != role) {
      throw ApiException('Bu akkaunt tanlangan rol uchun emas', 403);
    }
    _activeUser = rec.user;
    return rec.user;
  }

  @override
  Future<AppUser?> tryRestoreSession() async => _activeUser;

  @override
  Future<AppUser?> checkSession() async {
    final cur = _activeUser;
    if (cur == null) return null;
    for (final rec in _s.users.values) {
      if (rec.user.id == cur.id) {
        if (!rec.user.isActive || !rec.user.canLogin || rec.user.isArchived) {
          _activeUser = null;
          _onUnauthorized?.call('Hisobingiz bloklangan yoki faol emas. Qayta kiring.');
          return null;
        }
        _activeUser = rec.user;
        return rec.user;
      }
    }
    _activeUser = null;
    _onUnauthorized?.call('Hisobingiz topilmadi. Qayta kiring.');
    return null;
  }

  @override
  Future<void> logout() async {
    _activeUser = null;
  }
}

class MockProductRepository implements ProductRepository {
  MockProductRepository(this._s);
  final MockStore _s;

  @override
  Future<List<Product>> list({String? query}) async {
    final q = (query ?? '').trim().toLowerCase();
    final all = _s.products.where((p) =>
        q.isEmpty ||
        p.name.toLowerCase().contains(q) ||
        p.qrCode.toLowerCase().contains(q) ||
        p.sku.toLowerCase().contains(q) ||
        (p.color != null && p.color!.toLowerCase().contains(q)));
    return all.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  @override
  Future<Product?> findByCode(String code) async {
    final c = code.trim().toLowerCase();
    for (final p in _s.products) {
      if (p.qrCode.toLowerCase() == c ||
          (p.sku.isNotEmpty && p.sku.toLowerCase() == c)) {
        return p;
      }
    }
    return null;
  }

  @override
  Future<bool?> checkPriceBelowCost(int productId, double price) async {
    for (final p in _s.products) {
      if (p.id == productId) {
        return !p.isService && p.costPrice > 0 && price + 0.005 < p.costPrice;
      }
    }
    return null;
  }

  @override
  Future<Product> create(Product p, {double initialStock = 0}) async {
    if (p.qrCode.isNotEmpty && _s.products.any((e) => e.qrCode == p.qrCode)) {
      throw ApiException('SKU yoki QR-kod allaqachon mavjud', 409);
    }
    final created = Product(
      id: _s.nextProductId++,
      name: p.name,
      category: p.category,
      sku: p.sku,
      qrCode: p.qrCode,
      unit: p.unit,
      donaM2: p.donaM2,
      thickness: p.thickness,
      tileLength: p.tileLength,
      tileWidth: p.tileWidth,
      boxPieces: p.boxPieces,
      boxM2: p.boxM2,
      sort: p.sort,
      hasSorts: p.hasSorts,
      color: p.color,
      priceSort1: p.priceSort1,
      priceSort1_5: p.priceSort1_5,
      priceSort2: p.priceSort2,
      price: p.price,
      costPrice: p.costPrice,
      stock: initialStock,
      minStock: p.minStock,
      imageUrl: p.imageUrl,
    );
    _s.products.add(created);
    if (initialStock > 0) {
      _s.movements.add(StockMovementRecord(
        id: _s.nextId++,
        productId: created.id,
        qtyDelta: initialStock,
        kind: 'opening',
        note: 'Boshlang‘ich qoldiq',
        createdAt: DateTime.now(),
      ));
    }
    return created;
  }

  @override
  Future<Product> update(Product p) async {
    final i = _s.indexOf(p.id);
    if (i < 0) throw ApiException('Mahsulot topilmadi', 404);
    final old = _s.products[i];
    final updated = Product(
      id: p.id, name: p.name, category: p.category ?? old.category, sku: p.sku,
      qrCode: p.qrCode, unit: p.unit, donaM2: p.donaM2,
      thickness: p.thickness,
      tileLength: p.tileLength, tileWidth: p.tileWidth, boxPieces: p.boxPieces,
      boxM2: p.boxM2,
      sort: p.sort, hasSorts: p.hasSorts,
      color: p.color,
      priceSort1: p.priceSort1, priceSort1_5: p.priceSort1_5,
      priceSort2: p.priceSort2,
      price: p.price, costPrice: p.costPrice,
      stock: old.stock, // qoldiq faqat harakatlar orqali o'zgaradi
      minStock: p.minStock,
      imageUrl: p.imageUrl ?? old.imageUrl,
    );
    _s.products[i] = updated;
    return updated;
  }

  final List<Product> _deletedProducts = [];

  @override
  Future<void> deactivate(int id) async {
    final idx = _s.products.indexWhere((p) => p.id == id);
    if (idx >= 0) {
      final p = _s.products.removeAt(idx);
      _deletedProducts.add(p.copyWith(
        isActive: false,
        deletedAt: DateTime.now(),
        deletedByName: "Admin",
      ));
    }
  }

  @override
  Future<List<Product>> listDeleted() async =>
      List.unmodifiable(_deletedProducts);

  @override
  Future<Product> restore(int id) async {
    final idx = _deletedProducts.indexWhere((p) => p.id == id);
    if (idx < 0) throw ApiException('Mahsulot topilmadi', 404);
    final p = _deletedProducts.removeAt(idx).copyWith(
          isActive: true,
          deletedAt: null,
          deletedByName: null,
        );
    _s.products.add(p);
    return p;
  }

  @override
  Future<void> purgeAll() async {
    _deletedProducts.clear();
  }

  @override
  Future<void> purge(int id) async {
    _deletedProducts.removeWhere((p) => p.id == id);
  }

  @override
  Future<String> uploadImage(List<int> bytes, String filename) async {
    return 'https://images.unsplash.com/photo-1600585154340-be6161a56a0c?w=600&auto=format&fit=crop&q=80';
  }

  @override
  Future<Product> uploadProductImage(
      int productId, List<int> bytes, String filename) async {
    final p = _s.products.firstWhere((e) => e.id == productId);
    final updated = p.copyWith(
        imageUrl:
            'https://images.unsplash.com/photo-1600585154340-be6161a56a0c?w=600&auto=format&fit=crop&q=80');
    final i = _s.products.indexWhere((e) => e.id == productId);
    if (i >= 0) _s.products[i] = updated;
    return updated;
  }
}

class MockSalesRepository implements SalesRepository {
  MockSalesRepository(this._s);
  final MockStore _s;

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
    if (lines.isEmpty) throw ApiException('Savat bo‘sh', 400);
    // Server kabi: bloklangan mijozga (tanlab yoki ism/telefon bilan) savdo yo'q
    final nameQ = customerName?.trim().toLowerCase() ?? '';
    final phoneQ = customerPhone?.trim() ?? '';
    for (final c in _s.customers) {
      final same = (customerId != null && c.id == customerId) ||
          (customerId == null &&
              ((phoneQ.isNotEmpty && c.phone == phoneQ) ||
                  (nameQ.isNotEmpty && c.name.toLowerCase() == nameQ)));
      if (same && c.isBlocked) {
        throw ApiException('«${c.name}» mijozi bloklangan: unga savdo qilib bo‘lmaydi.', 400);
      }
    }
    final isOrder = status == 'order';
    if (isOrder && (customerName == null || customerName.trim().isEmpty)) {
      throw ApiException(
          'Buyurtma rasmiylashtirish uchun mijoz ko‘rsatilishi shart', 400);
    }

    final reserved = <int, double>{};
    var total = 0.0, cost = 0.0;
    for (final l in lines) {
      final i = _s.indexOf(l.product.id);
      if (i < 0) throw ApiException('Mahsulot topilmadi', 404);
      final p = _s.products[i];
      final q = l.baseQty;
      if (q <= 0) {
        throw ApiException('${p.name}: miqdor 0 dan katta bo‘lsin', 400);
      }
      if (!isOrder) {
        final available = p.stock - (reserved[p.id] ?? 0);
        if (q > available + 1e-9) {
          throw ApiException(
              '${p.name}: omborda yetarli emas (bor: $available ${p.unit})',
              400);
        }
      }
      reserved[p.id] = (reserved[p.id] ?? 0) + q;
      total += l.lineTotal;
      cost += q * p.costPrice;
    }
    if (paidAmount < 0 || paidAmount > total + 1e-6) {
      throw ApiException('To‘lov summasi noto‘g‘ri', 400);
    }
    final debt = total - paidAmount;
    if (!isOrder &&
        debt > 0.005 &&
        (customerName == null || customerName.trim().isEmpty)) {
      throw ApiException('Nasiya uchun mijoz ko‘rsatilishi shart', 400);
    }
    final saleId = _s.nextId++;

    if (!isOrder) {
      reserved.forEach((id, q) {
        _s.setStock(id, _s.products[_s.indexOf(id)].stock - q);
        _s.movements.add(StockMovementRecord(
          id: _s.nextId++,
          productId: id,
          qtyDelta: -q,
          kind: 'sale',
          note: 'Savdo #$saleId',
          createdAt: DateTime.now(),
        ));
      });
    }

    final res = SaleResult(
      id: saleId,
      total: total,
      paid: paidAmount,
      debt: debt,
      currencyRate: currencyRate,
      paidUzs: paidUzs ?? paidAmount,
      paidUsd: paidUsd ?? 0.0,
      status: status,
      note: note,
      customerId: customerId,
      customerName: customerName,
      customerPhone: customerPhone,
      customerPassport: customerPassport,
      customerPhotoUrl: customerPhotoUrl,
      cashierId: 1,
      cashierName: 'Alisher (Kassir)',
      paymentMethod: paymentMethod,
      createdAt: DateTime.now(),
      items: lines
          .map((l) => SaleItemRecord(
                productId: l.product.id,
                productName: l.displayName,
                quantity: l.baseQty,
                unitPrice: l.unitPrice,
                lineTotal: l.lineTotal,
              ))
          .toList(),
    );
    _s.sales.add(MockSaleEntry(result: res, cost: cost));

    _s.notifications.add(AppNotification(
      id: _s.nextId++,
      title: isOrder
          ? 'Yangi buyurtma qabul qilindi'
          : 'Yangi savdo amalga oshirildi',
      message: isOrder
          ? 'Buyurtma #$saleId: ${total.round()} so‘m (${customerName ?? 'Mijoz'})${paidAmount > 0 ? ', avans: ${paidAmount.round()} so‘m' : ''}'
          : 'Savdo #$saleId: ${total.round()} so‘m${customerName != null && customerName.isNotEmpty ? ' ($customerName)' : ''}',
      kind: isOrder ? 'order' : 'sale',
      isRead: false,
      createdAt: DateTime.now(),
    ));

    if (!isOrder) {
      reserved.forEach((id, q) {
        final p = _s.products[_s.indexOf(id)];
        if (p.stock <= 20) {
          _s.notifications.add(AppNotification(
            id: _s.nextId++,
            title: 'Ombor ogohlantirishi: Zaxira kam',
            message:
                '${p.name} mahsulotidan atigi ${p.stock.toStringAsFixed(1)} ${p.unit} qoldi!',
            kind: 'warning',
            isRead: false,
            createdAt: DateTime.now(),
          ));
        }
      });
    }

    return res;
  }

  @override
  Future<List<SaleResult>> listSales(
      {int limit = 50, String? status, int? customerId}) async {
    Iterable<MockSaleEntry> entries = _s.sales;
    if (status != null && status.isNotEmpty) {
      entries = entries.where((e) => e.result.status == status);
    }
    if (customerId != null) {
      entries = entries.where((e) => e.result.customerId == customerId);
    }
    final all = entries.map((e) => e.result).toList().reversed.toList();
    if (all.length > limit) return all.sublist(0, limit);
    return all;
  }

  // Namuna rejim: eslatmalar xotirada (chek -> (soni, oxirgisi))
  final Map<int, (int, DateTime)> _reminders = {};

  @override
  Future<List<SaleResult>> listDebts() async {
    return _s.sales
        .where((e) => e.result.debt > 0.005)
        .map((e) {
          final r = _reminders[e.result.id];
          return r == null
              ? e.result
              : e.result.copyWith(reminderCount: r.$1, lastReminderAt: r.$2);
        })
        .toList()
        .reversed
        .toList();
  }

  @override
  Future<void> recordReminder(List<int> saleIds,
      {required bool sent, String channel = 'sms'}) async {
    if (!sent) return; // ketmay qolgani hisoblanmaydi
    final now = DateTime.now();
    for (final id in saleIds.toSet()) {
      _reminders[id] = ((_reminders[id]?.$1 ?? 0) + 1, now);
    }
  }

  @override
  Future<SaleResult> payDebt(int saleId, double amount,
      {String method = 'cash'}) async {
    final entry = _s.sales.firstWhere(
      (e) => e.result.id == saleId,
      orElse: () => throw ApiException('Savdo topilmadi', 404),
    );
    if (amount <= 0 || amount > entry.result.debt + 0.01) {
      throw ApiException('To‘lov summasi noto‘g‘ri yoki qarzdan ortiq', 400);
    }
    final newPaid = entry.result.paid + amount;
    final newDebt =
        (entry.result.total - newPaid).clamp(0, double.infinity).toDouble();
    final updated = entry.result.copyWith(paid: newPaid, debt: newDebt);
    entry.result = updated;
    _s.notifications.add(AppNotification(
      id: _s.nextId++,
      title: 'Qarz to‘lovi qabul qilindi',
      message:
          'Mijoz ${entry.result.customerName ?? 'Mijoz'} ${amount.round()} so‘m to‘ladi ($method)',
      kind: 'payment',
      isRead: false,
      createdAt: DateTime.now(),
    ));
    return updated;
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
    final entry = _s.sales.firstWhere(
      (e) => e.result.id == saleId,
      orElse: () => throw ApiException('Buyurtma topilmadi', 404),
    );
    if (entry.result.status != 'order') {
      throw ApiException('Faqat faol buyurtmalarni topshirish mumkin', 400);
    }

    // Omborda mahsulot yetarliligini tekshiramiz
    for (final item in entry.result.items) {
      final idx = _s.indexOf(item.productId);
      if (idx < 0) {
        throw ApiException(
            '${item.productName}: mahsulot omborda topilmadi', 404);
      }
      final p = _s.products[idx];
      if (item.quantity > p.stock + 1e-9) {
        throw ApiException(
            '${p.name}: omborda yetarli emas (mavjud: ${p.stock.toStringAsFixed(1)} ${p.unit}, kerak: ${item.quantity.toStringAsFixed(1)})',
            400);
      }
    }

    // Ombordan yechamiz va harakat yozamiz
    for (final item in entry.result.items) {
      final idx = _s.indexOf(item.productId);
      final p = _s.products[idx];
      _s.setStock(p.id, p.stock - item.quantity);
      _s.movements.add(StockMovementRecord(
        id: _s.nextId++,
        productId: p.id,
        qtyDelta: -item.quantity,
        kind: 'sale',
        note:
            'Buyurtma topshirildi #$saleId (${entry.result.customerName ?? ''})',
        createdAt: DateTime.now(),
      ));
    }

    double newPaid = entry.result.paid;
    double newDebt = entry.result.debt;
    if (payAmount != null && payAmount > 0) {
      newPaid += payAmount;
      newDebt =
          (entry.result.total - newPaid).clamp(0, double.infinity).toDouble();
    }

    final updated = entry.result.copyWith(
      status: 'completed',
      receivedByName: receivedByName,
      receivedByPhone: receivedByPhone,
      deliveryType: deliveryType,
      receiverDocOrCar: receiverDocOrCar,
      fulfilledByName: 'Admin',
      fulfilledAt: DateTime.now(),
      note: note != null && note.isNotEmpty
          ? (entry.result.note != null
              ? '${entry.result.note} | Topshirish: $note'
              : note)
          : entry.result.note,
      paid: newPaid,
      debt: newDebt,
    );
    entry.result = updated;

    _s.notifications.add(AppNotification(
      id: _s.nextId++,
      title: 'Buyurtma topshirildi',
      message:
          'Buyurtma #$saleId mijozga topshirildi (${entry.result.customerName ?? 'Mijoz'})',
      kind: 'order',
      isRead: false,
      createdAt: DateTime.now(),
    ));

    return updated;
  }

  @override
  Future<SaleResult> restoreSale(int saleId) async =>
      throw ApiException('Tiklash faqat server bilan ishlaydi', 400);

  @override
  Future<SaleResult> cancelOrder(int saleId, {required String reason}) async {
    final entry = _s.sales.firstWhere(
      (e) => e.result.id == saleId,
      orElse: () => throw ApiException('Buyurtma topilmadi', 404),
    );
    if (entry.result.status == 'completed') {
      throw ApiException('Topshirilgan buyurtmani bekor qilib bo‘lmaydi', 400);
    }

    final updated = entry.result.copyWith(status: 'cancelled');
    entry.result = updated;

    _s.notifications.add(AppNotification(
      id: _s.nextId++,
      title: 'Buyurtma bekor qilindi',
      message:
          'Buyurtma #$saleId bekor qilindi (${entry.result.customerName ?? 'Mijoz'})',
      kind: 'warning',
      isRead: false,
      createdAt: DateTime.now(),
    ));

    return updated;
  }

  @override
  Future<SaleResult> returnSale(
    int saleId, {
    required List<({int productId, double quantity, int? line})> items,
    String? reason,
    bool force = false,
  }) async {
    final entry = _s.sales.firstWhere(
      (e) => e.result.id == saleId,
      orElse: () => throw ApiException('Savdo topilmadi', 404),
    );
    final sale = entry.result;

    // Chekda belgilangan muddat tekshiruvi
    if (sale.isReturnExpired) {
      throw ApiException(
          'Mahsulotni qaytarish muddati (${sale.returnDays} kun) o‘tgan! Savdo bundan ${sale.daysSinceSale} kun oldin qilingan.',
          400);
    }

    if (sale.status == 'cancelled' || sale.status == 'returned') {
      throw ApiException(
          'Ushbu savdo allaqachon bekor qilingan yoki qaytarilgan', 400);
    }
    if (sale.status == 'order') {
      throw ApiException(
          'Buyurtma hali topshirilmagan: qaytarish emas, bekor qilishdan foydalaning', 400);
    }

    double totalRefund = 0;
    final updatedItems = List<SaleItemRecord>.from(sale.items);

    for (final ret in items) {
      if (ret.quantity <= 0) continue;
      final line = ret.line;
      final itemIdx = (line != null &&
              line < updatedItems.length &&
              updatedItems[line].productId == ret.productId)
          ? line
          : updatedItems.indexWhere((it) => it.productId == ret.productId);
      if (itemIdx < 0) {
        throw ApiException('Mahsulot ushbu chekda topilmadi', 400);
      }
      final it = updatedItems[itemIdx];

      // Faqat toshga ishlov berilgan mahsulotlar bloklanadi (majburlab tanlanmagan bo'lsa)
      if (it.isStoneProcessed && !force) {
        throw ApiException(
            '\'${it.productName}\' maxsus razmerda kesib/ishlov berilgan! Kesilgan kafellar qaytarib olinmaydi.',
            400);
      }

      if (ret.quantity > it.quantity) {
        throw ApiException(
            'Qaytarish miqdori (${ret.quantity}) sotilgan miqdordan (${it.quantity}) ko‘p bo‘lishi mumkin emas',
            400);
      }

      totalRefund += ret.quantity * it.unitPrice;

      // Omborga qaytarish
      final pIdx = _s.products.indexWhere((p) => p.id == ret.productId);
      if (pIdx >= 0) {
        final p = _s.products[pIdx];
        _s.products[pIdx] = p.copyWith(stock: p.stock + ret.quantity);
        _s.movements.add(StockMovementRecord(
          id: _s.nextId++,
          productId: p.id,
          productName: p.name,
          qtyDelta: ret.quantity,
          kind: 'return',
          note: 'Chek #${sale.id} dan qaytarildi (Vozvrat): ${ret.quantity} ta',
          createdAt: DateTime.now(),
        ));
      }

      // Qatordagi miqdorni yangilash
      final newQty = it.quantity - ret.quantity;
      updatedItems[itemIdx] = SaleItemRecord(
        productId: it.productId,
        productName: it.productName,
        quantity: newQty,
        unitPrice: it.unitPrice,
        lineTotal: newQty * it.unitPrice,
      );
    }

    if (totalRefund <= 0) {
      throw ApiException(
          'Kamida bitta tovar qaytarish uchun tanlanishi kerak', 400);
    }

    final debtReduced = totalRefund < sale.debt ? totalRefund : sale.debt;
    final cashRefund = totalRefund - debtReduced;
    final newTotal = (sale.total - totalRefund).clamp(0.0, double.infinity);
    final newPaid = (sale.paid - cashRefund).clamp(0.0, double.infinity);
    final allReturned = updatedItems.every((it) => it.quantity <= 0);

    final updatedSale = sale.copyWith(
      total: newTotal,
      paid: newPaid,
      debt: (newTotal - newPaid).clamp(0.0, double.infinity),
      status:
          (allReturned || newTotal <= 0) ? 'returned' : 'partially_returned',
      note: '${sale.note ?? ''} [Qaytarildi: ${money(totalRefund)}]'.trim(),
      items: updatedItems,
    );

    entry.result = updatedSale;

    _s.notifications.add(AppNotification(
      id: _s.nextId++,
      title: 'Mahsulot qaytarildi (Vozvrat)',
      message:
          'Chek #${sale.id} bo‘yicha ${money(totalRefund)} miqdorida tovar qaytarib olindi.',
      kind: 'warning',
      isRead: false,
      createdAt: DateTime.now(),
    ));

    return updatedSale;
  }
}

class MockFinanceRepository implements FinanceRepository {
  MockFinanceRepository(this._s);
  final MockStore _s;

  @override
  Future<FinanceSummary> summary() async {
    final revenue = _s.sales.fold<double>(0, (a, e) => a + e.result.total);
    final cogs = _s.sales.fold<double>(0, (a, e) => a + e.cost);
    final paid = _s.sales.fold<double>(0, (a, e) => a + e.result.paid);
    final receivables = _s.sales.fold<double>(0, (a, e) => a + e.result.debt);
    final exp = _s.financeTransactions
        .where((t) => t.isExpense)
        .fold<double>(0, (a, e) => a + e.amount);

    var stockVal = 0.0;
    var stockCostVal = 0.0;
    for (final p in _s.products) {
      if (p.isService) continue;
      if (p.stock > 0) {
        stockVal += p.stock * p.price;
        stockCostVal += p.stock * p.costPrice;
      }
    }

    return FinanceSummary(
      revenue: revenue,
      cashCollected: paid,
      cogs: cogs,
      grossProfit: revenue - cogs,
      expenses: exp,
      netProfit: revenue - cogs - exp,
      receivables: receivables,
      stockValue: stockVal,
      stockCostValue: stockCostVal,
    );
  }

  @override
  Future<List<FinanceTransaction>> listTransactions({
    String? type,
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    int limit = 300,
  }) async {
    var list = List<FinanceTransaction>.from(_s.financeTransactions);
    if (type != null && type != 'Barchasi') {
      list = list.where((t) => t.type == type).toList();
    }
    if (category != null && category != 'Barchasi') {
      list = list.where((t) => t.category == category).toList();
    }
    if (dateFrom != null) {
      list = list
          .where((t) =>
              t.date.isAfter(dateFrom.subtract(const Duration(seconds: 1))))
          .toList();
    }
    if (dateTo != null) {
      list = list
          .where((t) => t.date.isBefore(dateTo.add(const Duration(days: 1))))
          .toList();
    }
    list.sort((a, b) => b.date.compareTo(a.date));
    return list.take(limit).toList();
  }

  @override
  Future<FinanceTransaction> addTransaction(FinanceTransaction tx) async {
    final newId = (_s.financeTransactions
            .map((e) => e.id)
            .fold(0, (a, b) => a > b ? a : b)) +
        1;
    final created = FinanceTransaction(
      id: newId,
      type: tx.type,
      category: tx.category,
      amount: tx.amount,
      paymentMethod: tx.paymentMethod,
      note: tx.note,
      date: tx.date,
      createdByName: 'Admin',
      source: 'expense',
    );
    _s.financeTransactions.insert(0, created);
    return created;
  }

  @override
  Future<void> deleteTransaction(int id) async {
    _s.financeTransactions.removeWhere((t) => t.id == id);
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
    final now = DateTime.now();
    final cName = curLabel ?? 'Noyabr';
    final pName = prevLabel ?? 'Oktyabr';
    return MonthlyComparison(
      current: MonthStats(
        monthName: cName,
        year: curDateTo?.year ?? now.year,
        revenue: 38500000,
        expenses: 18830000,
        cogs: 12500000,
        operationalExpenses: 6330000,
        netProfit: 19670000,
        salesCount: 42,
      ),
      previous: MonthStats(
        monthName: pName,
        year: prevDateTo?.year ?? now.year,
        revenue: 31200000,
        expenses: 16500000,
        cogs: 10200000,
        operationalExpenses: 6300000,
        netProfit: 14700000,
        salesCount: 35,
      ),
      revenueGrowthPercent: 23.4,
      expenseGrowthPercent: 14.1,
      netProfitGrowthPercent: 33.8,
    );
  }

  @override
  Future<List<RevenueBreakdownItem>> revenueBreakdown({
    DateTime? dateFrom,
    DateTime? dateTo,
    String groupBy = 'categories',
  }) async {
    if (groupBy == 'payment') {
      return const [
        RevenueBreakdownItem(category: 'Naqd pul', amount: 22500000, percentage: 58.4, count: 42, colorHex: '#10B981'),
        RevenueBreakdownItem(category: 'Plastik karta', amount: 9800000, percentage: 25.5, count: 21, colorHex: '#0284C7'),
        RevenueBreakdownItem(category: 'Bank o‘tkazmasi', amount: 4200000, percentage: 10.9, count: 6, colorHex: '#8B5CF6'),
        RevenueBreakdownItem(category: 'Qarz (Nasiya)', amount: 2000000, percentage: 5.2, count: 4, colorHex: '#F59E0B'),
      ];
    }
    return const [
      RevenueBreakdownItem(
        category: 'Marmar va travertin',
        amount: 19500000,
        percentage: 50.6,
        count: 24,
        colorHex: '#10B981',
      ),
      RevenueBreakdownItem(
        category: 'Kesish va ishlov berish xizmatlari',
        amount: 8200000,
        percentage: 21.3,
        count: 18,
        colorHex: '#3B82F6',
      ),
      RevenueBreakdownItem(
        category: 'Metalogranit va marmar toshlar',
        amount: 5400000,
        percentage: 14.0,
        count: 11,
        colorHex: '#8B5CF6',
      ),
      RevenueBreakdownItem(
        category: 'Keramogranit va kafel',
        amount: 3600000,
        percentage: 9.4,
        count: 9,
        colorHex: '#F59E0B',
      ),
      RevenueBreakdownItem(
        category: 'Yordamchi tovarlar (kley, sim, disk)',
        amount: 1800000,
        percentage: 4.7,
        count: 15,
        colorHex: '#EC4899',
      ),
    ];
  }

  @override
  Future<String> exportCsv({DateTime? dateFrom, DateTime? dateTo}) async {
    final txs = await listTransactions(dateFrom: dateFrom, dateTo: dateTo);
    final buf = StringBuffer();
    buf.writeln(
        '\uFEFF#;Sana;Turi;Kategoriya;To\'lov usuli;Summa (so\'m);Izoh;Mas\'ul');
    for (var i = 0; i < txs.length; i++) {
      final t = txs[i];
      final dt =
          '${t.date.day.toString().padLeft(2, '0')}.${t.date.month.toString().padLeft(2, '0')}.${t.date.year}';
      final typeStr = t.isIncome ? 'Kirim' : 'Chiqim';
      buf.writeln(
          '${i + 1};$dt;$typeStr;${t.category};${t.paymentMethod};${t.amount.toInt()};${t.note ?? ''};${t.createdByName ?? ''}');
    }
    return buf.toString();
  }
}

class MockProductionRepository implements ProductionRepository {
  MockProductionRepository(this._s);
  final MockStore _s;

  @override
  Future<List<ProductionTask>> list() async => _s.tasks.reversed.toList();

  @override
  Future<List<AppUser>> workers() async => _s.users.values
      .map((e) => e.user)
      .where((u) => u.role == Role.ishchi && u.isActive)
      .toList();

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
  }) async {
    final i = _s.indexOf(productId);
    if (i < 0) throw ApiException('Mahsulot topilmadi', 404);
    final w = _s.users.values.map((e) => e.user).firstWhere(
        (u) => u.id == workerId,
        orElse: () => const AppUser(
            id: 3,
            username: 'ishchi',
            fullName: 'Ishchi Bobur',
            role: Role.ishchi));
    final p = _s.products[i];
    _s.tasks.add(ProductionTask(
      id: _s.nextId++,
      productId: p.id,
      productName: p.name,
      unit: p.unit,
      assignedTo: w.id,
      workerName: w.fullName,
      planned: plannedQty,
      produced: 0,
      status: 'open',
      note: note,
      orderId: orderId,
      cutLength: cutLength,
      cutWidth: cutWidth,
      cutPieces: cutPieces,
      cutSpec: cutSpec,
    ));
    _s.notifications.add(AppNotification(
      id: _s.nextId++,
      title: 'Yangi ishlab chiqarish topshirig‘i',
      message: '${w.fullName}: ${p.name} ($plannedQty ${p.unit}) biriktirildi',
      kind: 'production',
      isRead: false,
      createdAt: DateTime.now(),
    ));
  }

  @override
  Future<void> report(int taskId, double producedQty,
      {double? wasteQty, String? note}) async {
    final ti = _s.tasks.indexWhere((t) => t.id == taskId);
    if (ti < 0) throw ApiException('Topshiriq topilmadi', 404);
    final t = _s.tasks[ti];
    if (t.status == 'done') throw ApiException('Topshiriq yopilgan', 400);
    final produced = t.produced + producedQty;
    final waste = (t.waste + (wasteQty ?? 0));
    _s.tasks[ti] = ProductionTask(
      id: t.id,
      productId: t.productId,
      productName: t.productName,
      unit: t.unit,
      assignedTo: t.assignedTo,
      workerName: t.workerName,
      planned: t.planned,
      produced: produced,
      waste: waste,
      status: produced >= t.planned ? 'done' : 'open',
      note: note ?? t.note,
      orderId: t.orderId,
      cutLength: t.cutLength,
      cutWidth: t.cutWidth,
      cutPieces: t.cutPieces,
      cutSpec: t.cutSpec,
    );
    final pi = _s.indexOf(t.productId);
    if (pi >= 0) {
      _s.setStock(t.productId, _s.products[pi].stock + producedQty);
    }
    _s.movements.add(StockMovementRecord(
      id: _s.nextId++,
      productId: t.productId,
      qtyDelta: producedQty,
      kind: 'production',
      note: 'Topshiriq #${t.id} bajarilishi',
      createdAt: DateTime.now(),
    ));
    _s.notifications.add(AppNotification(
      id: _s.nextId++,
      title: produced >= t.planned
          ? 'Ishlab chiqarish yakunlandi'
          : 'Ishlab chiqarish qayd etildi',
      message:
          '${t.workerName}: ${t.productName} ($producedQty ${t.unit} tayyorlandi)',
      kind: 'production',
      isRead: false,
      createdAt: DateTime.now(),
    ));
  }

  @override
  Future<void> approve(int taskId) async {
    final ti = _s.tasks.indexWhere((t) => t.id == taskId);
    if (ti < 0) throw ApiException('Topshiriq topilmadi', 404);
    final t = _s.tasks[ti];
    _s.tasks[ti] = ProductionTask(
      id: t.id,
      productId: t.productId,
      productName: t.productName,
      unit: t.unit,
      assignedTo: t.assignedTo,
      workerName: t.workerName,
      planned: t.planned,
      produced: t.produced,
      waste: t.waste,
      status: 'done',
      approvedBy: 1,
      approvedAt: DateTime.now(),
      note: t.note,
      orderId: t.orderId,
      cutLength: t.cutLength,
      cutWidth: t.cutWidth,
      cutPieces: t.cutPieces,
      cutSpec: t.cutSpec,
    );
  }

  @override
  Future<void> reject(int taskId, {String? reason}) async {
    final ti = _s.tasks.indexWhere((t) => t.id == taskId);
    if (ti < 0) throw ApiException('Topshiriq topilmadi', 404);
    final t = _s.tasks[ti];
    if (t.status == 'done') throw ApiException('Topshiriq yopilgan', 400);
    _s.tasks[ti] = ProductionTask(
      id: t.id,
      productId: t.productId,
      productName: t.productName,
      unit: t.unit,
      assignedTo: t.assignedTo,
      workerName: t.workerName,
      planned: t.planned,
      produced: t.produced,
      waste: t.waste,
      status: 'rejected',
      note:
          '${t.note ?? ""}${reason != null && reason.isNotEmpty ? ' [Qaytarildi: $reason]' : ' [Ishchi qaytardi]'}',
      approvedBy: t.approvedBy,
      approvedAt: t.approvedAt,
      orderId: t.orderId,
      cutLength: t.cutLength,
      cutWidth: t.cutWidth,
      cutPieces: t.cutPieces,
      cutSpec: t.cutSpec,
    );
    _s.notifications.add(AppNotification(
      id: _s.nextId++,
      title: 'Topshiriq qaytarildi',
      message:
          '${t.workerName}: ${t.productName} topshirig‘ini qaytardi${reason != null && reason.isNotEmpty ? ' ($reason)' : ''}',
      kind: 'production',
      isRead: false,
      createdAt: DateTime.now(),
    ));
  }
}

class MockUserRepository implements UserRepository {
  MockUserRepository(this._s);
  final MockStore _s;

  @override
  Future<List<AppUser>> list({String? role}) async {
    final all = _s.users.values.map((e) => e.user).where((u) => !u.isArchived);
    if (role != null && role.isNotEmpty) {
      return all.where((u) => u.role.code == role).toList();
    }
    return all.toList();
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
    if (role == Role.ishBoshqaruvchi) {
      final existingForeman = _s.users.values
          .any((e) => e.user.role == Role.ishBoshqaruvchi && e.user.isActive);
      if (existingForeman) {
        throw ApiException(
            'Tizimda faqat 1 ta Ish boshqaruvchi akkaunti bo‘lishi mumkin',
            400);
      }
    }
    final u = (canLogin && username != null && username.trim().isNotEmpty)
        ? username.trim()
        : 'worker_${_s.nextUserId}';
    if (canLogin && _s.users.containsKey(u)) {
      throw ApiException('Bu login allaqachon mavjud', 409);
    }
    final user = AppUser(
      id: _s.nextUserId++,
      username: u,
      fullName: fullName.trim(),
      role: role,
      salary: salary,
      salaryType: salaryType,
      isActive: true,
      canLogin: canLogin,
    );
    _s.users[u] = (password: canLogin ? (password ?? '') : '', user: user);
    return user;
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
    final entry = _s.users.entries.firstWhere(
      (e) => e.value.user.id == id,
      orElse: () => throw ApiException('Foydalanuvchi topilmadi', 404),
    );
    if (role == Role.ishBoshqaruvchi &&
        entry.value.user.role != Role.ishBoshqaruvchi) {
      final existingForeman = _s.users.values.any((e) =>
          e.user.role == Role.ishBoshqaruvchi &&
          e.user.isActive &&
          e.user.id != id);
      if (existingForeman) {
        throw ApiException(
            'Tizimda faqat 1 ta Ish boshqaruvchi akkaunti bo‘lishi mumkin',
            400);
      }
    }
    final oldUser = entry.value.user;
    final effectiveCanLogin = canLogin ?? oldUser.canLogin;
    final effectiveUsername =
        (effectiveCanLogin && username != null && username.isNotEmpty)
            ? username.trim()
            : oldUser.username;

    final updated = AppUser(
      id: oldUser.id,
      username: effectiveUsername,
      fullName: fullName ?? oldUser.fullName,
      role: role ?? oldUser.role,
      salary: salary ?? oldUser.salary,
      salaryType: salaryType ?? oldUser.salaryType,
      isActive: isActive ?? oldUser.isActive,
      canLogin: effectiveCanLogin,
      isOnShift: isOnShift ?? oldUser.isOnShift,
    );
    _s.users[entry.key] = (
      password: (effectiveCanLogin && password != null && password.isNotEmpty)
          ? password
          : entry.value.password,
      user: updated,
    );
    return updated;
  }

  @override
  Future<void> toggleShift(int id, bool onShift) async {
    final entry = _s.users.entries.firstWhere(
      (e) => e.value.user.id == id,
      orElse: () => throw ApiException('Foydalanuvchi topilmadi', 404),
    );
    final updated = entry.value.user.copyWith(isOnShift: onShift);
    _s.users[entry.key] = (password: entry.value.password, user: updated);
  }

  @override
  Future<void> archive(int id) async {
    final entry = _s.users.entries.firstWhere(
      (e) => e.value.user.id == id,
      orElse: () => throw ApiException('Foydalanuvchi topilmadi', 404),
    );
    final updated = entry.value.user.copyWith(
      isArchived: true,
      isActive: false,
      canLogin: false,
      isOnShift: false,
      archivedAt: DateTime.now(),
      archivedByName: "Admin",
    );
    _s.users[entry.key] = (password: entry.value.password, user: updated);
  }

  @override
  Future<List<AppUser>> listArchived() async =>
      _s.users.values.map((e) => e.user).where((u) => u.isArchived).toList();

  @override
  Future<AppUser> restore(int id) async {
    final entry = _s.users.entries.firstWhere(
      (e) => e.value.user.id == id,
      orElse: () => throw ApiException('Foydalanuvchi topilmadi', 404),
    );
    final updated = entry.value.user.copyWith(
      isArchived: false,
      isActive: true,
      canLogin: true,
      archivedAt: null,
      archivedByName: null,
    );
    _s.users[entry.key] = (password: entry.value.password, user: updated);
    return updated;
  }
}

class MockAttendanceRepository implements AttendanceRepository {
  MockAttendanceRepository(this._s);
  final MockStore _s;

  final Map<String, dynamic> _shiftConfig = {
    'start_time': '09:00',
    'end_time': '18:00',
    'daily_hours': 8,
    'grace_minutes': 10,
    'minute_penalty': true,
    'overtime_enabled': true,
    'auto_checkout': true,
  };

  @override
  Future<List<AttendanceRecord>> list(
      {String? date, String? month, int? userId}) async {
    var items = List<AttendanceRecord>.from(_s.attendances);
    if (date != null && date.isNotEmpty) {
      items = items.where((a) => a.date == date).toList();
    } else if (month != null && month.isNotEmpty) {
      items = items.where((a) => a.date.startsWith(month)).toList();
    }
    if (userId != null) {
      items = items.where((a) => a.userId == userId).toList();
    }

    // Ketdi qilinmasa kechgacha ketadigan vaqtgacha (18:00) avtomatik ketdi qiladi
    final now = DateTime.now();
    final todayStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    for (int i = 0; i < items.length; i++) {
      final a = items[i];
      if (a.checkIn != null && a.checkOut == null) {
        final parsedDate = DateTime.tryParse(a.date);
        if (parsedDate != null) {
          final shiftEnd = DateTime(
              parsedDate.year, parsedDate.month, parsedDate.day, 18, 0);
          if (a.date.compareTo(todayStr) < 0 ||
              (a.date == todayStr && now.isAfter(shiftEnd))) {
            final diffMins = shiftEnd.difference(a.checkIn!).inMinutes;
            final worked = (diffMins / 60.0).clamp(0.0, 24.0);
            final updated = a.copyWith(
              checkOut: shiftEnd,
              workedHours: double.parse(worked.toStringAsFixed(1)),
              note: a.note != null
                  ? '${a.note} · Avtomatik ketdi (18:00)'
                  : 'Avtomatik ketdi (18:00)',
            );
            items[i] = updated;
            final sIdx = _s.attendances.indexWhere((x) => x.id == a.id);
            if (sIdx >= 0) _s.attendances[sIdx] = updated;
          }
        }
      }
    }

    items.sort((a, b) => b.date.compareTo(a.date));
    return items;
  }

  @override
  Future<AttendanceRecord> checkIn(int userId,
      {DateTime? time, String? note}) async {
    final now = time ?? DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final user = _s.users.values
        .firstWhere((u) => u.user.id == userId,
            orElse: () => throw ApiException('Xodim topilmadi', 404))
        .user;

    final isLate = now.hour > 9 || (now.hour == 9 && now.minute > 15);
    final idx = _s.attendances
        .indexWhere((a) => a.userId == userId && a.date == dateStr);

    if (idx >= 0) {
      final existing = _s.attendances[idx];
      double hours = 0;
      if (existing.checkOut != null) {
        hours = double.parse(
            (existing.checkOut!.difference(now).inMinutes / 60.0)
                .clamp(0.0, 24.0)
                .toStringAsFixed(1));
      }
      final updated = existing.copyWith(
        checkIn: now,
        workedHours: hours > 0 ? hours : existing.workedHours,
        status: isLate ? 'late' : existing.status,
        note: note ?? existing.note,
      );
      _s.attendances[idx] = updated;
      return updated;
    } else {
      final rec = AttendanceRecord(
        id: _s.nextAttendanceId++,
        userId: userId,
        userName: user.fullName,
        date: dateStr,
        checkIn: now,
        status: isLate ? 'late' : 'present',
        note: note,
      );
      _s.attendances.add(rec);
      return rec;
    }
  }

  @override
  Future<AttendanceRecord> checkOut(int userId,
      {DateTime? time, String? note}) async {
    final now = time ?? DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final user = _s.users.values
        .firstWhere((u) => u.user.id == userId,
            orElse: () => throw ApiException('Xodim topilmadi', 404))
        .user;
    final idx = _s.attendances
        .indexWhere((a) => a.userId == userId && a.date == dateStr);

    if (idx >= 0) {
      final existing = _s.attendances[idx];
      double hours = 0;
      if (existing.checkIn != null) {
        hours = double.parse(
            (now.difference(existing.checkIn!).inMinutes / 60.0)
                .clamp(0.0, 24.0)
                .toStringAsFixed(1));
      }
      final updated = existing.copyWith(
        checkOut: now,
        workedHours: hours,
        note: note ?? existing.note,
      );
      _s.attendances[idx] = updated;
      return updated;
    } else {
      final rec = AttendanceRecord(
        id: _s.nextAttendanceId++,
        userId: userId,
        userName: user.fullName,
        date: dateStr,
        checkOut: now,
        status: 'present',
        note: note,
      );
      _s.attendances.add(rec);
      return rec;
    }
  }

  @override
  Future<void> bulkCheckIn(List<int> userIds,
      {DateTime? time, String? date}) async {
    final now = time ?? DateTime.now();
    for (final uid in userIds) {
      await checkIn(uid, time: now);
    }
  }

  @override
  Future<AttendanceRecord> saveRecord(AttendanceRecord record) async {
    final idx = _s.attendances.indexWhere((a) =>
        a.id == record.id ||
        (a.userId == record.userId && a.date == record.date));
    if (idx >= 0) {
      _s.attendances[idx] = record;
      return record;
    } else {
      final rec = record.copyWith(
          id: record.id > 0 ? record.id : _s.nextAttendanceId++);
      _s.attendances.add(rec);
      return rec;
    }
  }

  @override
  Future<List<SalaryReportItem>> getSalaryReport(
      {required String month, int totalWorkingDays = 26}) async {
    // Xo'jayinga (admin) oylik to'lanmaydi!
    final users = _s.users.values
        .map((e) => e.user)
        .where((u) => u.isActive && u.role != Role.admin)
        .toList();
    final atts = await list(month: month);

    final userAtts = <int, List<AttendanceRecord>>{};
    for (final a in atts) {
      userAtts.putIfAbsent(a.userId, () => []).add(a);
    }

    final reportItems = <SalaryReportItem>[];
    for (final u in users) {
      final uList = userAtts[u.id] ?? [];
      final worked = uList.where((a) => a.status != 'absent').toList();
      final daysWorked = worked.length;
      final hoursWorked = worked.fold(0.0, (sum, a) => sum + a.workedHours);
      final daysLate = uList.where((a) => a.status == 'late').length;

      final payKey = '${u.id}_$month';
      // Server kabi: «Ish haqi» chiqimlari (izohida ism va oy) + paySalary bilan belgilanganlar
      final paidFromFinance = _s.financeTransactions
          .where((t) =>
              t.type == 'expense' &&
              t.category.toLowerCase().contains('ish haqi') &&
              (t.note ?? '').contains(u.fullName) &&
              (t.note ?? '').contains('($month)'))
          .fold(0.0, (sum, t) => sum + t.amount);
      final paidAmount = (_s.paidSalaries[payKey] ?? 0.0) + paidFromFinance;

      final baseSal = u.salary;
      final dayRate = totalWorkingDays > 0 ? (baseSal / totalWorkingDays) : 0.0;
      final hourlyRate = dayRate / 8.0;
      final minuteRate = hourlyRate / 60.0;

      // Minutbay kechikish va overtime (qo'shimcha ish) hisobi
      double totalLateDeduction = 0;
      double totalOvertimeBonus = 0;

      for (final a in worked) {
        if (a.checkIn != null) {
          final expectedStart =
              DateTime(a.checkIn!.year, a.checkIn!.month, a.checkIn!.day, 9, 0);
          final diffMins = a.checkIn!.difference(expectedStart).inMinutes;
          if (diffMins > 10) {
            totalLateDeduction += diffMins * minuteRate;
          }
        }
        if (a.workedHours > 8.0) {
          totalOvertimeBonus += (a.workedHours - 8.0) * hourlyRate;
        }
      }

      double calculated = 0;
      double deduction = 0;
      final manualBonus = _s.manualBonuses[payKey] ?? 0.0;
      double bonus = totalOvertimeBonus.roundToDouble() + manualBonus;

      if (u.salaryType == 'trip' || u.role == Role.haydovchi) {
        calculated = u.salary > 0 ? (u.salary * 12) : 1800000;
        deduction = 0;
        bonus = 0;
      } else if (u.salaryType == 'daily') {
        calculated = u.salary * daysWorked;
        deduction = totalLateDeduction > 0
            ? totalLateDeduction.roundToDouble()
            : (u.salary * 0.1 * daysLate).roundToDouble();
      } else if (u.salaryType == 'hourly') {
        calculated = u.salary * hoursWorked;
        deduction = totalLateDeduction.roundToDouble();
      } else {
        calculated =
            (dayRate * (daysWorked > 0 ? daysWorked : totalWorkingDays))
                .roundToDouble();
        deduction = totalLateDeduction > 0
            ? totalLateDeduction.roundToDouble()
            : (dayRate * 0.1 * daysLate).roundToDouble();
      }

      final rawNet =
          (calculated + bonus - deduction).clamp(0.0, double.infinity);
      final remainingSalary = (rawNet - paidAmount).clamp(0.0, double.infinity);
      final isPaid = (paidAmount >= rawNet && rawNet > 0) ||
          (paidAmount > 0 && remainingSalary == 0);

      reportItems.add(SalaryReportItem(
        userId: u.id,
        fullName: u.fullName,
        role: u.role.label,
        baseSalary: u.salary,
        salaryType: u.salaryType,
        daysWorked: daysWorked > 0 ? daysWorked : totalWorkingDays,
        monthDays: totalWorkingDays,
        hoursWorked: hoursWorked > 0 ? hoursWorked : (totalWorkingDays * 8.0),
        daysLate: daysLate,
        calculatedSalary: calculated,
        bonus: bonus,
        deduction: deduction,
        netSalary: rawNet,
        paidAmount: paidAmount,
        remainingSalary: remainingSalary,
        isPaid: isPaid,
      ));
    }
    return reportItems;
  }

  final Map<int, String> _badges = {};
  final List<ScanRow> _scans = [];

  @override
  Future<StaffBadgeInfo> badge(int userId) async {
    final u = _s.users.values.map((e) => e.user).where((x) => x.id == userId).firstOrNull;
    if (u == null) throw ApiException('Xodim topilmadi', 404);
    final code = _badges.putIfAbsent(userId, () => 'NKX1-mock$userId');
    return StaffBadgeInfo(userId: userId, fullName: u.fullName, role: u.role.code, code: code);
  }

  @override
  Future<StaffBadgeInfo> renewBadge(int userId) async {
    _badges[userId] = 'NKX1-mock$userId-${DateTime.now().microsecondsSinceEpoch}';
    return badge(userId);
  }

  @override
  Future<ScanResult> scan(String code, {String? device, DateTime? scannedAt}) async {
    var uid = _badges.entries.where((e) => e.value == code).map((e) => e.key).firstOrNull;
    if (uid == null && (code.startsWith('NKX3-') || code.startsWith('NKX4-'))) {
      uid = int.tryParse(code.split('-')[1]); // sinov rejimi: telefon kodi imzosi tekshirilmaydi
    }
    if (uid == null) throw ApiException('QR karta tanilmadi', 404);
    final u = _s.users.values.map((e) => e.user).firstWhere((x) => x.id == uid);
    final now = scannedAt ?? DateTime.now();
    final active = _scans.where((s) => s.userId == uid && !s.cancelled).toList();
    final last = active.isEmpty ? null : active.last;
    final kind = last?.kind == 'in' ? 'out' : 'in';
    final pair = last != null && now.difference(last.scannedAt!).inMinutes < 15;
    if (pair) {
      _scans[_scans.indexOf(last)] = ScanRow(
          id: last.id, userId: uid, fullName: u.fullName, kind: last.kind,
          scannedAt: last.scannedAt, cancelled: true);
    }
    _scans.add(ScanRow(
        id: _scans.length + 1, userId: uid, fullName: u.fullName, kind: kind,
        scannedAt: now, cancelled: pair, pending: !pair));
    return ScanResult(
      userId: uid,
      fullName: u.fullName,
      kind: kind,
      result: pair ? 'cancelled_pair' : 'confirmed_later',
      scannedAt: now,
      confirmAt: now.add(const Duration(minutes: 15)),
      message: kind == 'in' ? 'Kirdi' : 'Chiqdi',
    );
  }

  @override
  Future<List<ScanRow>> scans({String? date}) async => _scans.reversed.toList();

  @override
  Future<String> myQr({required int userId}) async => (await badge(userId)).code;

  @override
  Future<String> myQrKey({required int userId}) async => 'mock-key-$userId';

  @override
  Future<MySalary> mySalary({required String month, required int userId}) async {
    final all = await getSalaryReport(month: month);
    final r = all.firstWhere((e) => e.userId == userId,
        orElse: () => SalaryReportItem(
            userId: userId, fullName: '', role: 'ishchi', baseSalary: 0,
            calculatedSalary: 0, netSalary: 0));
    final days = (await list(month: month)).where((a) => a.userId == userId).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    return MySalary(
      report: r,
      payments: r.paidAmount > 0 ? [SalaryMoveItem(amount: r.paidAmount, note: 'Ish haqi / Avans')] : const [],
      days: days,
    );
  }

  @override
  Future<void> paySalary(int userId, String month, double amount) async {
    final key = '${userId}_$month';
    _s.paidSalaries[key] = (_s.paidSalaries[key] ?? 0.0) + amount;
  }

  @override
  Future<void> addBonus(int userId, String month, double amount,
      {String? reason}) async {
    final key = '${userId}_$month';
    _s.manualBonuses[key] = (_s.manualBonuses[key] ?? 0.0) + amount;
  }

  @override
  Future<Map<String, dynamic>> getShiftConfig() async =>
      Map<String, dynamic>.from(_shiftConfig);

  @override
  Future<void> updateShiftConfig(Map<String, dynamic> config) async {
    _shiftConfig.addAll(config);
  }
}

class MockStockRepository implements StockRepository {
  MockStockRepository(this._s);
  final MockStore _s;

  @override
  Future<List<StockMovementRecord>> movements({int? productId, String? kind}) async {
    return _s.movements
        .where((m) =>
            (productId == null || m.productId == productId) &&
            (kind == null || m.kind == kind))
        .toList()
        .reversed
        .toList();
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
    final i = _s.indexOf(productId);
    if (i < 0) throw ApiException('Mahsulot topilmadi', 404);
    final p = _s.products[i];
    final oldStock = p.stock < 0 ? 0 : p.stock;
    final newStock = oldStock + quantity;
    final newCost =
        ((oldStock * p.costPrice) + (quantity * unitCost)) / newStock;
    _s.products[i] = Product(
      id: p.id,
      name: p.name,
      sku: p.sku,
      qrCode: p.qrCode,
      unit: p.unit,
      donaM2: p.donaM2,
      price: p.price,
      costPrice: newCost,
      stock: newStock,
    );
    _s.movements.add(StockMovementRecord(
      id: _s.nextId++,
      productId: productId,
      productName: p.name,
      qtyDelta: quantity,
      kind: 'purchase',
      note: note ?? 'Xarid kirimi',
      createdByName: 'Admin',
      unitCost: unitCost,
      createdAt: DateTime.now(),
    ));
    _s.notifications.add(AppNotification(
      id: _s.nextId++,
      title: 'Omborga tovar kirimi',
      message: '${p.name}: +$quantity ${p.unit} qabul qilindi',
      kind: 'system',
      isRead: false,
      createdAt: DateTime.now(),
    ));
  }

  @override
  Future<void> adjust({
    required int productId,
    required double delta,
    required String note,
  }) async {
    final i = _s.indexOf(productId);
    if (i < 0) throw ApiException('Mahsulot topilmadi', 404);
    final p = _s.products[i];
    if (p.stock + delta < 0) {
      throw ApiException('Qoldiq manfiy bo‘lib qoladi', 400);
    }
    _s.setStock(productId, p.stock + delta);
    _s.movements.add(StockMovementRecord(
      id: _s.nextId++,
      productId: productId,
      qtyDelta: delta,
      kind: 'adjustment',
      note: note,
      createdAt: DateTime.now(),
    ));
    final sign = delta > 0 ? '+' : '';
    _s.notifications.add(AppNotification(
      id: _s.nextId++,
      title: 'Ombor qoldig‘i tuzatildi',
      message: '${p.name}: $sign$delta ${p.unit} ($note)',
      kind: 'warning',
      isRead: false,
      createdAt: DateTime.now(),
    ));
  }

  @override
  Future<void> deleteMovement(int id) async {
    _s.movements.removeWhere((m) => m.id == id);
  }

  @override
  Future<void> payPurchaseDebt(int id, {double? amount, String method = 'cash'}) async {
    final i = _s.movements.indexWhere((m) => m.id == id);
    if (i < 0) return;
    final m = _s.movements[i];
    final total = m.totalCost ?? m.qtyDelta.abs() * (m.unitCost ?? 0);
    final paid = m.paidAmount ?? 0;
    final debt = (total - paid).clamp(0, double.infinity).toDouble();
    final pay = amount ?? debt;
    _s.movements[i] = m.copyWith(
      paymentMethod: m.paymentMethod ?? 'debt',
      totalCost: total,
      paidAmount: paid + pay,
      debt: (debt - pay).clamp(0, double.infinity).toDouble(),
      payments: [
        ...m.payments,
        PurchasePaymentRecord(id: m.payments.length + 1, amount: pay, method: method, createdAt: DateTime.now()),
      ],
    );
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
    final i = _s.movements.indexWhere((m) => m.id == id);
    if (i < 0) return;
    final total = quantity * unitCost;
    final paid = paymentMethod == 'debt' ? (paidAmount ?? 0) : total;
    _s.movements[i] = _s.movements[i].copyWith(
      qtyDelta: quantity,
      unitCost: unitCost,
      totalCost: total,
      supplier: supplier,
      paymentMethod: paymentMethod,
      paidAmount: paid,
      debt: (total - paid).clamp(0, double.infinity).toDouble(),
      dueDate: dueDate,
      note: note,
    );
  }

  @override
  Future<void> cleanPurchases() async {
    _s.movements.removeWhere((m) => m.kind == 'purchase');
  }
}

class MockNotificationRepository implements NotificationRepository {
  MockNotificationRepository(this._s);
  final MockStore _s;

  @override
  Future<List<AppNotification>> list({int limit = 50}) async {
    final list = _s.notifications.reversed.toList();
    if (list.length > limit) return list.sublist(0, limit);
    return list;
  }

  @override
  Future<void> markRead(int id) async {
    final idx = _s.notifications.indexWhere((n) => n.id == id);
    if (idx >= 0) {
      _s.notifications[idx] = _s.notifications[idx].copyWith(isRead: true);
    }
  }

  @override
  Future<void> markAllRead() async {
    for (int i = 0; i < _s.notifications.length; i++) {
      _s.notifications[i] = _s.notifications[i].copyWith(isRead: true);
    }
  }
}

class MockCustomerRepository implements CustomerRepository {
  MockCustomerRepository(this._s);
  final MockStore _s;

  @override
  Future<List<Customer>> listCustomers({String? query}) async {
    await Future.delayed(const Duration(milliseconds: 60));
    List<Customer> list;
    if (query == null || query.trim().isEmpty) {
      list = List.of(_s.customers);
    } else {
      final q = query.trim().toLowerCase();
      list = _s.customers.where((c) {
        return c.name.toLowerCase().contains(q) ||
            (c.phone ?? '').toLowerCase().contains(q) ||
            (c.passport ?? '').toLowerCase().contains(q);
      }).toList();
    }
    return list.map((c) {
      final local = LocalImageStore.getCustomerImage(c.id, c.phone, c.name);
      if (local != null && local.isNotEmpty) {
        return c.copyWith(photoUrl: local);
      }
      return c;
    }).toList();
  }

  @override
  Future<Customer> getCustomer(int id) async {
    final c = _s.customers.firstWhere((x) => x.id == id,
        orElse: () => throw ApiException('Mijoz topilmadi', 404));
    final local = LocalImageStore.getCustomerImage(c.id, c.phone, c.name);
    if (local != null && local.isNotEmpty) {
      return c.copyWith(photoUrl: local);
    }
    return c;
  }

  @override
  Future<Customer> createCustomer(Customer customer) async {
    final c = customer.copyWith(id: _s.nextId++, createdAt: DateTime.now());
    _s.customers.add(c);
    if (c.photoUrl != null && c.photoUrl!.isNotEmpty) {
      LocalImageStore.saveCustomerImage(c.id, c.photoUrl, c.phone, c.name);
    }
    return c;
  }

  @override
  Future<Customer> updateCustomer(Customer customer) async {
    final idx = _s.customers.indexWhere((x) => x.id == customer.id);
    if (idx < 0) throw ApiException('Mijoz topilmadi', 404);
    _s.customers[idx] = customer;
    if (customer.photoUrl != null && customer.photoUrl!.isNotEmpty) {
      LocalImageStore.saveCustomerImage(
          customer.id, customer.photoUrl, customer.phone, customer.name);
    }
    return customer;
  }

  @override
  Future<String> uploadCustomerImage(List<int> bytes, String filename) async {
    return 'data:image/jpeg;base64,${base64Encode(bytes)}';
  }

  @override
  Future<void> deleteCustomer(int id) async {
    final idx = _s.customers.indexWhere((x) => x.id == id);
    if (idx >= 0) {
      _s.customers.removeAt(idx);
    }
  }

  Customer _setBlocked(int id, bool blocked, String? reason) {
    final idx = _s.customers.indexWhere((x) => x.id == id);
    if (idx < 0) throw ApiException('Mijoz topilmadi', 404);
    final c = _s.customers[idx];
    final next = Customer(
      id: c.id,
      name: c.name,
      phone: c.phone,
      passport: c.passport,
      photoUrl: c.photoUrl,
      createdAt: c.createdAt,
      totalSpent: c.totalSpent,
      totalDebt: c.totalDebt,
      salesCount: c.salesCount,
      isBlocked: blocked,
      blockedReason: blocked ? reason : null,
      blockedAt: blocked ? DateTime.now() : null,
      blockedByName: blocked ? 'Xo‘jayin' : null,
    );
    _s.customers[idx] = next;
    return next;
  }

  @override
  Future<Customer> blockCustomer(int id, {String? reason}) async =>
      _setBlocked(id, true, reason);

  @override
  Future<Customer> unblockCustomer(int id) async => _setBlocked(id, false, null);
}

class MockDeliveryRepository implements DeliveryRepository {
  MockDeliveryRepository(this._s);
  final MockStore _s;

  @override
  Future<List<Delivery>> list(
      {String? status, String? query, int? driverId}) async {
    await Future.delayed(const Duration(milliseconds: 60));
    var list = List.of(_s.deliveries);
    if (driverId != null) {
      list = list.where((d) => d.driverId == driverId).toList();
    }
    if (status != null && status.isNotEmpty && status != 'all') {
      list = list.where((d) => d.status == status).toList();
    }
    if (query != null && query.trim().isNotEmpty) {
      final q = query.trim().toLowerCase();
      list = list.where((d) {
        return d.vehicleNumber.toLowerCase().contains(q) ||
            d.driverName.toLowerCase().contains(q) ||
            d.recipientName.toLowerCase().contains(q) ||
            (d.destinationAddress ?? '').toLowerCase().contains(q) ||
            d.items.any((i) => i.productName.toLowerCase().contains(q));
      }).toList();
    }
    list.sort((a, b) => b.id.compareTo(a.id));
    return list;
  }

  @override
  Future<Delivery> get(int id) async {
    return _s.deliveries.firstWhere(
      (d) => d.id == id,
      orElse: () => throw ApiException('Yetkazib berish yozuvi topilmadi', 404),
    );
  }

  @override
  Future<Delivery> create(Delivery delivery) async {
    final d = delivery.copyWith(
      id: _s.nextDeliveryId++,
      createdAt: DateTime.now(),
      dispatchTime: delivery.status == 'on_the_way'
          ? DateTime.now()
          : delivery.dispatchTime,
      deliveredTime: delivery.status == 'delivered'
          ? DateTime.now()
          : delivery.deliveredTime,
    );
    _s.deliveries.insert(0, d);
    return d;
  }

  @override
  Future<Delivery> update(Delivery delivery) async {
    final idx = _s.deliveries.indexWhere((x) => x.id == delivery.id);
    if (idx < 0) throw ApiException('Yetkazib berish yozuvi topilmadi', 404);
    _s.deliveries[idx] = delivery;
    return delivery;
  }

  @override
  Future<Delivery> updateStatus(int id, String status) async {
    final idx = _s.deliveries.indexWhere((x) => x.id == id);
    if (idx < 0) throw ApiException('Yetkazib berish yozuvi topilmadi', 404);
    final cur = _s.deliveries[idx];
    final updated = cur.copyWith(
      status: status,
      dispatchTime: status == 'on_the_way' && cur.dispatchTime == null
          ? DateTime.now()
          : cur.dispatchTime,
      deliveredTime: status == 'delivered' ? DateTime.now() : cur.deliveredTime,
    );
    _s.deliveries[idx] = updated;
    return updated;
  }

  @override
  Future<Delivery> accept(int id) async {
    final idx = _s.deliveries.indexWhere((x) => x.id == id);
    if (idx < 0) throw ApiException('Yetkazib berish yozuvi topilmadi', 404);
    final cur = _s.deliveries[idx];
    final updated = cur.copyWith(
      status: 'on_the_way',
      dispatchTime: cur.dispatchTime ?? DateTime.now(),
    );
    _s.deliveries[idx] = updated;
    return updated;
  }

  @override
  Future<Delivery> reject(int id) async {
    final idx = _s.deliveries.indexWhere((x) => x.id == id);
    if (idx < 0) throw ApiException('Yetkazib berish yozuvi topilmadi', 404);
    final cur = _s.deliveries[idx];
    final updated = cur.copyWith(
      driverId: null,
      driverName: 'Ochiq (barchaga)',
      status: 'loading',
      note: cur.note != null ? '${cur.note} | [Rad etildi]' : '[Rad etildi]',
    );
    _s.deliveries[idx] = updated;
    return updated;
  }

  @override
  Future<void> delete(int id) async {
    _s.deliveries.removeWhere((d) => d.id == id);
  }
}
