double parseNum(dynamic v) {
  if (v == null) return 0;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ??
      0; // backend Decimal'ni satr sifatida yuboradi
}

double? parseNumOrNull(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

DateTime? parseDate(dynamic v) {
  if (v == null) return null;
  final dt = DateTime.tryParse(v.toString());
  if (dt == null) return null;
  return dt.isUtc ? dt.toLocal() : dt;
}

enum Role {
  master('master', 'Tizim Muhandisi'),
  admin('admin', 'Admin (Xo‘jayin)'),
  boshliq('boshliq', 'Boshliq'),
  kassir('kassir', 'Kassir'),
  ishBoshqaruvchi('ish_boshqaruvchi', 'Ish boshqaruvchi'),
  ishchi('ishchi', 'Ishchi'),
  haydovchi('haydovchi', 'Haydovchi'),
  studio('studio', 'Reklama Studio (Monitor)');

  const Role(this.code, this.label);
  final String code;
  final String label;

  /// Boshliq roli: hamma joyga kira oladi, barcha ma'lumotlarni o'qiydi,
  /// lekin faqat kassa amaliyotlari (sotish va buyurtma saqlash) ishlaydi.
  bool get isReadOnlyManager => this == Role.boshliq;

  static Role fromCode(String c) =>
      Role.values.firstWhere((r) => r.code == c, orElse: () => Role.ishchi);
}

class AppUser {
  final int id;
  final String username;
  final String fullName;
  final Role role;
  final double salary;
  final String salaryType; // 'monthly', 'daily', 'hourly'
  final bool isActive;
  final bool canLogin;
  final bool isOnShift;
  final bool isArchived;
  final DateTime? archivedAt;
  final String? archivedByName;

  const AppUser({
    required this.id,
    required this.username,
    required this.fullName,
    required this.role,
    this.salary = 0,
    this.salaryType = 'monthly',
    this.isActive = true,
    this.canLogin = true,
    this.isOnShift = true,
    this.isArchived = false,
    this.archivedAt,
    this.archivedByName,
  });

  factory AppUser.fromJson(Map<String, dynamic> j) {
    final rawCanLogin = j['can_login'];
    final uName = (j['username'] ?? '').toString();
    final bool canLogin = rawCanLogin is bool
        ? rawCanLogin
        : (uName.isNotEmpty && !uName.startsWith('worker_'));

    return AppUser(
      id: (j['id'] as num?)?.toInt() ?? 0,
      username: uName,
      fullName: (j['full_name'] ?? j['username'] ?? '').toString(),
      role: Role.fromCode((j['role'] ?? 'ishchi').toString()),
      salary: parseNum(j['salary']),
      salaryType: (j['salary_type'] ?? 'monthly').toString(),
      isActive: (j['is_active'] ?? true) as bool,
      canLogin: canLogin,
      isOnShift: (j['is_on_shift'] ?? true) as bool,
      isArchived: (j['is_archived'] ?? false) as bool,
      archivedAt: j['archived_at'] == null
          ? null
          : DateTime.tryParse(j['archived_at'].toString()),
      archivedByName: j['archived_by_name']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'full_name': fullName,
        'role': role.code,
        'salary': salary,
        'salary_type': salaryType,
        'is_active': isActive,
        'can_login': canLogin,
        'is_on_shift': isOnShift,
        'is_archived': isArchived,
        if (archivedAt != null) 'archived_at': archivedAt!.toIso8601String(),
        if (archivedByName != null) 'archived_by_name': archivedByName,
      };

  AppUser copyWith({
    int? id,
    String? username,
    String? fullName,
    Role? role,
    double? salary,
    String? salaryType,
    bool? isActive,
    bool? canLogin,
    bool? isOnShift,
    bool? isArchived,
    DateTime? archivedAt,
    String? archivedByName,
  }) =>
      AppUser(
        id: id ?? this.id,
        username: username ?? this.username,
        fullName: fullName ?? this.fullName,
        role: role ?? this.role,
        salary: salary ?? this.salary,
        salaryType: salaryType ?? this.salaryType,
        isActive: isActive ?? this.isActive,
        canLogin: canLogin ?? this.canLogin,
        isOnShift: isOnShift ?? this.isOnShift,
        isArchived: isArchived ?? this.isArchived,
        archivedAt: archivedAt ?? this.archivedAt,
        archivedByName: archivedByName ?? this.archivedByName,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppUser && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

class AttendanceRecord {
  final int id;
  final int userId;
  final String? userName;
  final String date; // YYYY-MM-DD
  final DateTime? checkIn;
  final DateTime? checkOut;
  final double workedHours;
  final String status; // 'present', 'late', 'absent', 'half_day'
  final String? note;

  const AttendanceRecord({
    required this.id,
    required this.userId,
    this.userName,
    required this.date,
    this.checkIn,
    this.checkOut,
    this.workedHours = 0,
    this.status = 'present',
    this.note,
  });

  factory AttendanceRecord.fromJson(Map<String, dynamic> j) => AttendanceRecord(
        id: (j['id'] as num?)?.toInt() ?? 0,
        userId: (j['user_id'] as num?)?.toInt() ?? 0,
        userName: j['user_name']?.toString(),
        date: (j['date'] ?? '').toString(),
        checkIn: parseDate(j['check_in']),
        checkOut: parseDate(j['check_out']),
        workedHours: parseNum(j['worked_hours']),
        status: (j['status'] ?? 'present').toString(),
        note: j['note']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'user_id': userId,
        'user_name': userName,
        'date': date,
        'check_in': checkIn?.toIso8601String(),
        'check_out': checkOut?.toIso8601String(),
        'worked_hours': workedHours,
        'status': status,
        'note': note,
      };

  AttendanceRecord copyWith({
    int? id,
    int? userId,
    String? userName,
    String? date,
    DateTime? checkIn,
    DateTime? checkOut,
    double? workedHours,
    String? status,
    String? note,
  }) =>
      AttendanceRecord(
        id: id ?? this.id,
        userId: userId ?? this.userId,
        userName: userName ?? this.userName,
        date: date ?? this.date,
        checkIn: checkIn ?? this.checkIn,
        checkOut: checkOut ?? this.checkOut,
        workedHours: workedHours ?? this.workedHours,
        status: status ?? this.status,
        note: note ?? this.note,
      );
}

/// Xodim kabineti: shu oydagi o'z davomati, ishlab topgani, ish orasida olgan pullari va qoldig'i.
class MySalary {
  final SalaryReportItem report;
  final List<SalaryMoveItem> payments; // avans / oylik sifatida olingan pullar
  final List<SalaryMoveItem> bonuses; // mukofotlar
  final List<AttendanceRecord> days;

  const MySalary({
    required this.report,
    this.payments = const [],
    this.bonuses = const [],
    this.days = const [],
  });

  factory MySalary.fromJson(Map<String, dynamic> j) {
    List<SalaryMoveItem> moves(dynamic v) => (v as List? ?? const [])
        .map((e) => SalaryMoveItem.fromJson(e as Map<String, dynamic>))
        .toList();
    return MySalary(
      report: SalaryReportItem.fromJson(j['report'] as Map<String, dynamic>),
      payments: moves(j['payments']),
      bonuses: moves(j['bonuses']),
      days: (j['days'] as List? ?? const [])
          .map((e) => AttendanceRecord.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

/// Eshikdagi skaner natijasi
class ScanResult {
  final int userId;
  final String fullName;
  final String kind; // in | out
  final String result; // confirmed_later | cancelled_pair | repeat
  final DateTime? scannedAt;
  final DateTime? confirmAt;
  final String message;
  const ScanResult({
    required this.userId,
    required this.fullName,
    required this.kind,
    required this.result,
    this.scannedAt,
    this.confirmAt,
    this.message = '',
  });
  factory ScanResult.fromJson(Map<String, dynamic> j) => ScanResult(
        userId: (j['user_id'] as num?)?.toInt() ?? 0,
        fullName: (j['full_name'] ?? '').toString(),
        kind: (j['kind'] ?? 'in').toString(),
        result: (j['result'] ?? '').toString(),
        scannedAt: parseDate(j['scanned_at']),
        confirmAt: parseDate(j['confirm_at']),
        message: (j['message'] ?? '').toString(),
      );
}

class ScanRow {
  final int id;
  final int userId;
  final String fullName;
  final String kind;
  final DateTime? scannedAt;
  final bool cancelled;
  final bool pending;
  const ScanRow({
    required this.id,
    required this.userId,
    required this.fullName,
    required this.kind,
    this.scannedAt,
    this.cancelled = false,
    this.pending = false,
  });
  factory ScanRow.fromJson(Map<String, dynamic> j) => ScanRow(
        id: (j['id'] as num?)?.toInt() ?? 0,
        userId: (j['user_id'] as num?)?.toInt() ?? 0,
        fullName: (j['full_name'] ?? '').toString(),
        kind: (j['kind'] ?? 'in').toString(),
        scannedAt: parseDate(j['scanned_at']),
        cancelled: j['cancelled'] == true,
        pending: j['pending'] == true,
      );
}

class StaffBadgeInfo {
  final int userId;
  final String fullName;
  final String role;
  final String code;
  const StaffBadgeInfo(
      {required this.userId, required this.fullName, required this.role, required this.code});
  factory StaffBadgeInfo.fromJson(Map<String, dynamic> j) => StaffBadgeInfo(
        userId: (j['user_id'] as num?)?.toInt() ?? 0,
        fullName: (j['full_name'] ?? '').toString(),
        role: (j['role'] ?? '').toString(),
        code: (j['code'] ?? '').toString(),
      );
}

class SalaryMoveItem {
  final DateTime? date;
  final double amount;
  final String? note;
  const SalaryMoveItem({this.date, required this.amount, this.note});

  factory SalaryMoveItem.fromJson(Map<String, dynamic> j) => SalaryMoveItem(
        date: parseDate(j['date']),
        amount: parseNum(j['amount']),
        note: j['note']?.toString(),
      );
}

class SalaryReportItem {
  final int userId;
  final String fullName;
  final String role;
  final double baseSalary;
  final String salaryType;
  final int daysWorked;
  final int monthDays; // shu oydagi kalendar kunlari (28-31), server hisoblaydi
  final double hoursWorked;
  final int daysLate;
  final double calculatedSalary;
  double bonus;
  double deduction;
  final double netSalary;
  final double paidAmount;
  final double remainingSalary;
  bool isPaid;

  SalaryReportItem({
    required this.userId,
    required this.fullName,
    required this.role,
    required this.baseSalary,
    this.salaryType = 'monthly',
    this.daysWorked = 0,
    this.monthDays = 0,
    this.hoursWorked = 0,
    this.daysLate = 0,
    required this.calculatedSalary,
    this.bonus = 0,
    this.deduction = 0,
    required this.netSalary,
    this.paidAmount = 0,
    this.remainingSalary = 0,
    this.isPaid = false,
  });

  factory SalaryReportItem.fromJson(Map<String, dynamic> j) => SalaryReportItem(
        userId: (j['user_id'] as num?)?.toInt() ?? 0,
        fullName: (j['full_name'] ?? '').toString(),
        role: (j['role'] ?? 'ishchi').toString(),
        baseSalary: parseNum(j['base_salary']),
        salaryType: (j['salary_type'] ?? 'monthly').toString(),
        daysWorked: (j['days_worked'] as num?)?.toInt() ?? 0,
        monthDays: (j['month_days'] as num?)?.toInt() ?? 0,
        hoursWorked: parseNum(j['hours_worked']),
        daysLate: (j['days_late'] as num?)?.toInt() ?? 0,
        calculatedSalary: parseNum(j['calculated_salary']),
        bonus: parseNum(j['bonus']),
        deduction: parseNum(j['deduction']),
        netSalary: parseNum(j['net_salary']),
        paidAmount: parseNum(j['paid_amount']),
        remainingSalary: parseNum(j['remaining_salary']),
        isPaid: (j['is_paid'] ?? false) as bool,
      );

  Map<String, dynamic> toJson() => {
        'user_id': userId,
        'full_name': fullName,
        'role': role,
        'base_salary': baseSalary,
        'salary_type': salaryType,
        'days_worked': daysWorked,
        'month_days': monthDays,
        'hours_worked': hoursWorked,
        'days_late': daysLate,
        'calculated_salary': calculatedSalary,
        'bonus': bonus,
        'deduction': deduction,
        'net_salary': netSalary,
        'paid_amount': paidAmount,
        'remaining_salary': remainingSalary,
        'is_paid': isPaid,
      };
}

const List<String> standardProductCategories = [
  'Marmar',
  'Kerama granit',
  'Kafel',
  'Tayyor mahsulot',
  'Xomashyo',
  'Qo‘shimcha',
];

String? _cleanColor(String? c) {
  if (c == null || c.trim().isEmpty) return null;
  final t = c.trim();
  if (RegExp(r'sort|\d+\s*[/x*X×]\s*\d+', caseSensitive: false).hasMatch(t)) {
    return null;
  }
  return t;
}

class Product {
  final int id;
  final String name;
  final String?
      category; // Standart kategoriyalar: Granit, Kerama granit, Kafel, Marmar, Tayyor mahsulot, Xomashyo, Qo‘shimcha
  final String sku;
  final String qrCode;
  final String unit; // m2, dona, kg, m
  final double? donaM2; // faqat toshlar uchun (0.25)
  final double? thickness; // tosh qalinligi (sm, masalan: 2.0 sm)
  final double?
      tileLength; // kafel/keramogranit bo'yi (sm, masalan: 60 yoki 120 sm)
  final double? tileWidth; // kafel/keramogranit eni (sm, masalan: 60 sm)
  final int? boxPieces; // 1 pachkadagi donalar soni (masalan: 4 dona)
  final double? boxM2; // 1 pachka kvadrati (m2)
  final String? sort; // 1, 1.5, 2, 3, oliy
  final bool hasSorts; // 1, 1.5, 2 sortlari mavjudligi (kassada tanlanadi)
  final String?
      color; // rangi (masalan: Ko'k, Oq, Qora yoki vergul bilan ajratilgan)
  final double? priceSort1; // 1-sort narxi
  final double? priceSort1_5; // 1.5-sort narxi
  final double? priceSort2; // 2-sort narxi
  final double price; // bazaviy birlik narxi
  final double costPrice;
  final double stock;
  final double reservedQty; // buyurtmalar uchun band qilingan zaxira
  final int? rawMaterialId; // xomashyo (blok yoki plita)
  final double? wasteRatio; // sarf/chiqindi koeffitsiyenti (masalan: 1.15)
  final double? cuttingRate; // ustaga 1 m2 ishbay haq
  final double
      minStock; // kamida qancha bo'lishi kerak (ogohlantirish chegarasi)
  final String? imageUrl;
  final bool isActive;
  final DateTime? deletedAt;
  final String? deletedByName;

  const Product({
    required this.id,
    required this.name,
    this.category,
    this.sku = '',
    this.qrCode = '',
    required this.unit,
    this.donaM2,
    this.thickness,
    this.tileLength,
    this.tileWidth,
    this.boxPieces,
    this.boxM2,
    this.sort,
    this.hasSorts = false,
    this.color,
    this.priceSort1,
    this.priceSort1_5,
    this.priceSort2,
    required this.price,
    this.costPrice = 0,
    this.stock = 0,
    this.reservedQty = 0,
    this.rawMaterialId,
    this.wasteRatio,
    this.cuttingRate,
    this.minStock = 15,
    this.imageUrl,
    this.isActive = true,
    this.deletedAt,
    this.deletedByName,
  });

  double? get effectiveDonaM2 {
    if (donaM2 != null && donaM2! > 0) return donaM2;
    if (tileLength != null &&
        tileWidth != null &&
        tileLength! > 0 &&
        tileWidth! > 0) {
      return (tileLength! * tileWidth!) / 10000.0;
    }
    return null;
  }

  bool get hasDona =>
      (unit == 'm2' || unit == 'm²') &&
      effectiveDonaM2 != null &&
      effectiveDonaM2! > 0;

  String get donaM2Formatted {
    final m = effectiveDonaM2;
    if (m == null || m <= 0) return '';
    var s = m.toStringAsFixed(m * 100 == (m * 100).roundToDouble() ? 2 : 3);
    s = s.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    return '$s m²';
  }

  /// Kesish va toshga ishlov berish xizmatlari uchun yaroqli tosh/plita mahsuloti.
  /// Akfix, kley, disk, sim kabi kesib bo'lmaydigan asbob va yelimlar MUTLAQO kiritilmaydi.
  bool get isCuttableStone {
    if (category == 'Xizmat') return false;
    final cat = (category ?? '').toLowerCase().trim();
    final nm = name.toLowerCase().trim();
    final sk = sku.toLowerCase().trim();

    // 1. Kesib bo'lmaydigan qo'shimcha tovarlar, yelimlar, asbob-uskunalar (Akfix, kley, disk, sim va h.k.)
    const nonCuttableKeywords = [
      'akfix',
      'kley',
      'yelim',
      'disk',
      'cherepashka',
      'sim',
      'sement',
      'germetik',
      'asbob',
      'instrument',
      'pistolet',
      'rizak',
      'qalam',
      'esk',
      'demehot',
      'demhot',
      'gul',
    ];
    for (final kw in nonCuttableKeywords) {
      if (nm.contains(kw) || sk.contains(kw)) {
        return false;
      }
    }

    if (cat == 'qo‘shimcha' ||
        cat == "qo'shimcha" ||
        cat == 'xomashyo' ||
        cat == 'tayyor mahsulot') {
      return false;
    }

    // 2. Yaroqli tosh/kafel toifalari
    if (cat.contains('keram') ||
        cat.contains('kafel') ||
        cat.contains('granit') ||
        cat.contains('marmar') ||
        cat.contains('travertin') ||
        cat.contains('tosh')) {
      return true;
    }

    // 3. Nomida yoki o'lchamlarida tosh/kafel belgilari bo'lsa
    if (nm.contains('keram') ||
        nm.contains('kafel') ||
        nm.contains('granit') ||
        nm.contains('marmar') ||
        nm.contains('travertin') ||
        nm.contains('tosh') ||
        nm.contains('saroy') ||
        nm.contains('miramir') ||
        nm.contains('angola') ||
        nm.contains('tan brown') ||
        nm.contains('tambrovun') ||
        nm.contains('kokkoz') ||
        sk.startsWith('ks')) {
      return true;
    }

    if (tileLength != null &&
        tileWidth != null &&
        tileLength! > 0 &&
        tileWidth! > 0) {
      return true;
    }

    return false;
  }

  /// Keramogranit yoki kafel (standart list/plita o'lchami bo'lgan) mahsulot
  bool get isTileOrCeramic {
    if (!isCuttableStone) return false;
    final cat = (category ?? '').toLowerCase();
    final nm = name.toLowerCase();
    return cat.contains('keram') ||
        cat.contains('kafel') ||
        nm.contains('keram') ||
        nm.contains('kafel') ||
        (tileLength != null &&
            tileWidth != null &&
            tileLength! > 0 &&
            tileWidth! > 0);
  }

  bool get isTile => isTileOrCeramic;
  bool get isStoneOrTile => isCuttableStone;
  bool get hasPachka =>
      unit == 'm2' ||
      unit == 'm²' ||
      unit == 'kv' ||
      isTileOrCeramic ||
      (boxPieces != null && boxPieces! > 0) ||
      (boxM2 != null && boxM2! > 0) ||
      (effectiveBoxM2 != null && effectiveBoxM2! > 0);
  double? get effectiveBoxM2 {
    if (boxM2 != null && boxM2! > 0) return boxM2;
    if (donaM2 != null && boxPieces != null && boxPieces! > 0) {
      return donaM2! * boxPieces!;
    }
    if (tileLength != null &&
        tileWidth != null &&
        tileLength! > 0 &&
        tileWidth! > 0) {
      final single = (tileLength! * tileWidth!) / 10000.0;
      final pcs = (boxPieces != null && boxPieces! > 0)
          ? boxPieces!
          : (tileLength! >= 120 || tileWidth! >= 120 ? 2 : 4);
      return single * pcs;
    }
    if (donaM2 != null && donaM2! > 0) {
      final pcs = (boxPieces != null && boxPieces! > 0) ? boxPieces! : 2;
      return donaM2! * pcs;
    }
    // Avtomatik tovar nomi yoki sortidan razmerni aniqlash (masalan: 120/60, 60x60, 80x80, 30x90)
    final match =
        RegExp(r'(\d{2,3})\s*[/x*X×]\s*(\d{2,3})').firstMatch('$name $sort');
    if (match != null) {
      final l = double.tryParse(match.group(1)!);
      final w = double.tryParse(match.group(2)!);
      if (l != null && w != null && l > 0 && w > 0) {
        final single = (l * w) / 10000.0;
        final pcs = (boxPieces != null && boxPieces! > 0)
            ? boxPieces!
            : (l >= 120 || w >= 120 ? 2 : 4);
        return single * pcs;
      }
    }
    if (unit == 'm2' || unit == 'm²') {
      return 1.44;
    }
    return null;
  }

  List<String> get availableColors {
    if (color == null || color!.trim().isEmpty) return const [];
    final c = color!.trim();
    if (RegExp(r'sort|\d+\s*[/x*X×]\s*\d+', caseSensitive: false).hasMatch(c)) {
      return const [];
    }
    return c
        .split(RegExp(r'[,•|]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && !RegExp(r'^\d+$').hasMatch(s))
        .toList();
  }

  bool get hasMultipleColors => availableColors.length > 1;

  /// Xizmatlar (kesish, silliqlash, faska, chizish) mahsulotlar katalogiga aralashmasligi uchun
  bool get isService => category?.trim().toLowerCase() == 'xizmat';

  double priceForSort(String? s) {
    if (s == '1' && priceSort1 != null && priceSort1! > 0) return priceSort1!;
    if (s == '1.5' && priceSort1_5 != null && priceSort1_5! > 0) {
      return priceSort1_5!;
    }
    if (s == '2' && priceSort2 != null && priceSort2! > 0) return priceSort2!;
    return price;
  }

  String get sortLabel {
    if (sort != null && sort!.isNotEmpty) {
      final s = sort!.trim();
      final lower = s.toLowerCase();
      if (lower == 'oliy' || lower == 'oliy sort') return 'Oliy sort';
      final m = RegExp(r'^(?:sort\s*)?(1|1\.5|2|3)(?:\s*sort)?$',
              caseSensitive: false)
          .firstMatch(s);
      if (m != null) {
        return '${m.group(1)}-sort';
      }
      return s;
    }
    if (color != null && color!.isNotEmpty) {
      return color!.trim();
    }
    final match =
        RegExp(r'\((1|1\.5|2|3|Oliy|oliy)[ -]sort\)', caseSensitive: false)
            .firstMatch(name);
    if (match != null) {
      final s = match.group(1)!;
      return s.toLowerCase() == 'oliy' ? 'Oliy sort' : 'sort $s';
    }
    if (hasSorts) {
      return '1 • 1.5 • 2 sort';
    }
    return '';
  }

  String get effectiveCategory {
    final c = category?.trim();
    if (c != null && c.isNotEmpty) {
      return c;
    }
    final nm = name.toLowerCase();
    if (nm.contains('marmar') || nm.contains('travertin')) {
      return 'Marmar';
    }
    if (nm.contains('granit') ||
        nm.contains('miramir') ||
        nm.contains('saroy') ||
        nm.contains('angola') ||
        nm.contains('tan brown') ||
        nm.contains('tambrovun')) {
      return 'Granit';
    }
    if (nm.contains('keram') ||
        nm.contains('metalogranit') ||
        nm.contains('kristal') ||
        nm.contains('nomalum') ||
        nm.contains('sherxon')) {
      return 'Kerama granit';
    }
    if (nm.contains('kafel')) {
      return 'Kafel';
    }
    if (nm.contains('kley') ||
        nm.contains('akfix') ||
        nm.contains('benfix') ||
        nm.contains('dermax') ||
        nm.contains('disk') ||
        nm.contains('charx') ||
        nm.contains('gul')) {
      return 'Qo‘shimcha';
    }
    if (nm.contains('sim') || nm.contains('esk') || nm.contains('yinjiahong')) {
      return 'Xomashyo';
    }
    if (nm.contains('stol') ||
        nm.contains('demehot') ||
        nm.contains('demhot')) {
      return 'Tayyor mahsulot';
    }
    // Kategoriya kelmay qolsa yoki aniqlanmasa, avtomatik ravishda "Qo‘shimcha" bo'ladi
    return 'Qo‘shimcha';
  }

  Product copyWith({
    int? id,
    String? name,
    String? category,
    String? sku,
    String? qrCode,
    String? unit,
    double? donaM2,
    double? thickness,
    double? tileLength,
    double? tileWidth,
    int? boxPieces,
    double? boxM2,
    String? sort,
    bool? hasSorts,
    String? color,
    double? priceSort1,
    double? priceSort1_5,
    double? priceSort2,
    double? price,
    double? costPrice,
    double? stock,
    double? minStock,
    String? imageUrl,
    bool? isActive,
    DateTime? deletedAt,
    String? deletedByName,
  }) =>
      Product(
        id: id ?? this.id,
        name: name ?? this.name,
        category: category ?? this.category,
        sku: sku ?? this.sku,
        qrCode: qrCode ?? this.qrCode,
        unit: unit ?? this.unit,
        donaM2: donaM2 ?? this.donaM2,
        thickness: thickness ?? this.thickness,
        tileLength: tileLength ?? this.tileLength,
        tileWidth: tileWidth ?? this.tileWidth,
        boxPieces: boxPieces ?? this.boxPieces,
        boxM2: boxM2 ?? this.boxM2,
        sort: sort ?? this.sort,
        hasSorts: hasSorts ?? this.hasSorts,
        color: color ?? this.color,
        priceSort1: priceSort1 ?? this.priceSort1,
        priceSort1_5: priceSort1_5 ?? this.priceSort1_5,
        priceSort2: priceSort2 ?? this.priceSort2,
        price: price ?? this.price,
        costPrice: costPrice ?? this.costPrice,
        stock: stock ?? this.stock,
        minStock: minStock ?? this.minStock,
        imageUrl: imageUrl ?? this.imageUrl,
        isActive: isActive ?? this.isActive,
        deletedAt: deletedAt ?? this.deletedAt,
        deletedByName: deletedByName ?? this.deletedByName,
      );

  factory Product.fromJson(Map<String, dynamic> j) => Product(
        id: (j['id'] as num?)?.toInt() ?? 0,
        name: (j['name'] ?? '').toString(),
        category: () {
          final c = j['category']?.toString().trim();
          if (c != null && c.isNotEmpty) {
            if (c.toLowerCase() == 'granit') {
              return 'Marmar';
            }
            return c;
          }
          final nm = (j['name'] ?? '').toString().toLowerCase();
          if (nm.contains('miramir') ||
              nm.contains('saroy') ||
              nm.contains('angola') ||
              nm.contains('tan brown') ||
              nm.contains('tambrovun') ||
              nm.contains('kokkoz') ||
              nm.contains('marmar') ||
              nm.contains('travertin') ||
              nm.contains('granit')) {
            return 'Marmar';
          }
          if (nm.contains('keram') ||
              nm.contains('metalogranit') ||
              nm.contains('kristal') ||
              nm.contains('nomalum') ||
              nm.contains('sherxon')) {
            return 'Kerama granit';
          }
          if (nm.contains('kafel')) {
            return 'Kafel';
          }
          if (nm.contains('kley') ||
              nm.contains('akfix') ||
              nm.contains('benfix') ||
              nm.contains('dermax') ||
              nm.contains('disk') ||
              nm.contains('charx') ||
              nm.contains('gul')) {
            return 'Qo‘shimcha';
          }
          if (nm.contains('sim') ||
              nm.contains('esk') ||
              nm.contains('yinjiahong')) {
            return 'Xomashyo';
          }
          if (nm.contains('stol') ||
              nm.contains('demehot') ||
              nm.contains('demhot')) {
            return 'Tayyor mahsulot';
          }
          // Kategoriya kelmay qolsa, avtomatik ravishda "Qo‘shimcha" bo'ladi
          return 'Qo‘shimcha';
        }(),
        sku: (j['sku'] ?? '').toString(),
        qrCode: (j['qr_code'] ?? '').toString(),
        unit: (j['unit'] ?? 'm²').toString(),
        donaM2: j['dona_m2'] == null ? null : parseNum(j['dona_m2']),
        thickness: j['thickness'] == null ? null : parseNum(j['thickness']),
        tileLength:
            j['tile_length'] == null ? null : parseNum(j['tile_length']),
        tileWidth: j['tile_width'] == null ? null : parseNum(j['tile_width']),
        boxPieces: (j['box_pieces'] as num?)?.toInt(),
        boxM2: j['box_m2'] == null ? null : parseNum(j['box_m2']),
        sort: j['sort']?.toString(),
        hasSorts: j['has_sorts'] == true,
        color: _cleanColor(j['color']?.toString()),
        priceSort1:
            j['price_sort1'] == null ? null : parseNum(j['price_sort1']),
        priceSort1_5:
            j['price_sort1_5'] == null ? null : parseNum(j['price_sort1_5']),
        priceSort2:
            j['price_sort2'] == null ? null : parseNum(j['price_sort2']),
        price: parseNum(j['price']),
        costPrice: parseNum(j['cost_price']),
        stock: parseNum(j['stock']),
        reservedQty: parseNum(j['reserved_qty']),
        rawMaterialId: (j['raw_material_id'] as num?)?.toInt(),
        wasteRatio:
            j['waste_ratio'] == null ? null : parseNum(j['waste_ratio']),
        cuttingRate:
            j['cutting_rate'] == null ? null : parseNum(j['cutting_rate']),
        minStock: j['min_stock'] == null ? 15.0 : parseNum(j['min_stock']),
        imageUrl:
            (j['image_url'] != null && j['image_url'].toString().isNotEmpty)
                ? j['image_url'].toString()
                : null,
        isActive: j['is_active'] != false,
        deletedAt: j['deleted_at'] == null
            ? null
            : DateTime.tryParse(j['deleted_at'].toString()),
        deletedByName: j['deleted_by_name']?.toString(),
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Product && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;

  Map<String, dynamic> toJson({double initialStock = 0}) => {
        'id': id,
        'name': name,
        'category': category,
        'sku': sku.isEmpty ? null : sku,
        'qr_code': qrCode.isEmpty ? null : qrCode,
        'unit': unit,
        'dona_m2': donaM2,
        'thickness': thickness,
        'tile_length': tileLength,
        'tile_width': tileWidth,
        'box_pieces': boxPieces,
        'box_m2': boxM2,
        'sort': sort,
        'has_sorts': hasSorts,
        'color': color,
        'price_sort1': priceSort1,
        'price_sort1_5': priceSort1_5,
        'price_sort2': priceSort2,
        'price': price,
        'cost_price': costPrice,
        'stock': stock,
        'min_stock': minStock,
        'initial_stock': initialStock,
        if (rawMaterialId != null) 'raw_material_id': rawMaterialId,
        if (wasteRatio != null) 'waste_ratio': wasteRatio,
        if (cuttingRate != null) 'cutting_rate': cuttingRate,
        'image_url': imageUrl,
      };
}

class CartLine {
  final Product product;
  double quantity;
  bool inDona;
  bool inPachka; // Pachkada sotish (Kafel / Kerama granit)
  String? sort; // '1', '1.5', '2'
  String? color; // rangi (masalan: Ko'k, Oq, Qora)
  double? cutLength; // metrda
  double? cutWidth; // metrda
  double? cutThickness; // santimetrda (sm)
  int? cutPieces; // donasi
  String? cutSpec; // masalan: '1.2 × 0.6 m (2 sm, 5 dona)'
  double? unitPriceOverride;

  /// Kassada qalamcha bilan shu savdo uchun qo'yilgan bir martalik narx.
  /// Xizmat narxi va umumiy chegirma ham unitPriceOverride'ni o'zgartiradi,
  /// shuning uchun qo'lda kiritilgan narx alohida saqlanadi.
  double? manualPrice;

  CartLine(
    this.product, {
    this.quantity = 1,
    this.inDona = false,
    this.inPachka = false,
    this.sort,
    this.color,
    this.cutLength,
    this.cutWidth,
    this.cutThickness,
    this.cutPieces,
    this.cutSpec,
    this.unitPriceOverride,
    this.manualPrice,
  }) {
    if (product.hasSorts && sort == null) {
      sort = '1.5';
    }
    if (color == null && product.availableColors.isNotEmpty) {
      color = product.availableColors.first;
    } else if (color == null &&
        product.color != null &&
        product.color!.isNotEmpty) {
      color = product.color;
    }
  }

  double get unitPrice => unitPriceOverride ?? product.priceForSort(sort);

  /// Mahsulotning asl (ro'yxatdagi) narxi.
  double get basePrice => product.priceForSort(sort);

  bool get isPriceLowered =>
      manualPrice != null && manualPrice! < basePrice - 0.005;
  bool get isPriceRaised =>
      manualPrice != null && manualPrice! > basePrice + 0.005;

  /// Narx mahsulot tannarxidan pastmi (xizmatlarda tannarx tekshirilmaydi).
  bool isBelowCostAt(double price) =>
      !product.isService && price + 0.005 < product.costPrice;
  bool get isBelowCost => isBelowCostAt(unitPrice);

  /// Qalamcha bilan arzonlashtirishdan chiqqan chegirma (butun miqdor uchun).
  double get priceDiscount =>
      isPriceLowered ? (basePrice - manualPrice!) * baseQty : 0;

  double get baseQty {
    if (inPachka && product.effectiveBoxM2 != null) {
      return double.parse(
          (quantity * product.effectiveBoxM2!).toStringAsFixed(3));
    }
    if (inDona && product.hasDona) {
      return double.parse(
          (quantity * (product.effectiveDonaM2 ?? product.donaM2 ?? 1.0))
              .toStringAsFixed(3));
    }
    return quantity;
  }

  double get lineTotal => baseQty * unitPrice;

  static String _formatQty(double v) {
    if (v == v.roundToDouble()) return v.toInt().toString();
    return v
        .toStringAsFixed(2)
        .replaceAll(RegExp(r'0+$'), '')
        .replaceAll(RegExp(r'\.$'), '');
  }

  String get displayName {
    final col = (color != null &&
            color!.isNotEmpty &&
            !product.name.toLowerCase().contains(color!.toLowerCase()))
        ? ' ($color)'
        : '';
    final s = (sort != null && sort!.isNotEmpty) ? ' [$sort-sort]' : '';
    final c = (cutSpec != null && cutSpec!.isNotEmpty) ? ' [$cutSpec]' : '';
    final qStr = _formatQty(quantity);
    final p = inPachka ? ' ($qStr pachka)' : (inDona ? ' ($qStr dona)' : '');
    return '${product.name}$col$s$c$p';
  }

  CartLine copy() => CartLine(
        product,
        quantity: quantity,
        inDona: inDona,
        inPachka: inPachka,
        sort: sort,
        color: color,
        cutLength: cutLength,
        cutWidth: cutWidth,
        cutThickness: cutThickness,
        cutPieces: cutPieces,
        cutSpec: cutSpec,
        unitPriceOverride: unitPriceOverride,
        manualPrice: manualPrice,
      );

  Map<String, dynamic> toJson() => {
        'product': product.toJson(),
        'quantity': quantity,
        'inDona': inDona,
        'inPachka': inPachka,
        'sort': sort,
        'color': color,
        'cutLength': cutLength,
        'cutWidth': cutWidth,
        'cutThickness': cutThickness,
        'cutPieces': cutPieces,
        'cutSpec': cutSpec,
        'unitPriceOverride': unitPriceOverride,
        'manualPrice': manualPrice,
      };

  factory CartLine.fromJson(Map<String, dynamic> j) {
    final prodMap = j['product'] as Map<String, dynamic>;
    final prod = Product.fromJson(prodMap);
    return CartLine(
      prod,
      quantity: (j['quantity'] as num?)?.toDouble() ?? 1.0,
      inDona: j['inDona'] == true,
      inPachka: j['inPachka'] == true,
      sort: j['sort']?.toString(),
      color: j['color']?.toString(),
      cutLength: (j['cutLength'] as num?)?.toDouble(),
      cutWidth: (j['cutWidth'] as num?)?.toDouble(),
      cutThickness: (j['cutThickness'] as num?)?.toDouble(),
      cutPieces: (j['cutPieces'] as num?)?.toInt(),
      cutSpec: j['cutSpec']?.toString(),
      unitPriceOverride: (j['unitPriceOverride'] as num?)?.toDouble(),
      // Eski Namuna Kafel savatlarida manualPrice belgi (true) bo'lib saqlangan
      manualPrice: j['manualPrice'] is num
          ? (j['manualPrice'] as num).toDouble()
          : (j['manualPrice'] == true
              ? (j['unitPriceOverride'] as num?)?.toDouble()
              : null),
    );
  }
}

class HeldCart {
  final String id;
  final String label;
  final DateTime createdAt;
  final List<CartLine> lines;

  HeldCart({
    required this.id,
    required this.label,
    required this.createdAt,
    required this.lines,
  });

  double get total => lines.fold(0, (a, l) => a + l.lineTotal);
  int get count => lines.length;

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'createdAt': createdAt.toIso8601String(),
        'lines': lines.map((l) => l.toJson()).toList(),
      };

  factory HeldCart.fromJson(Map<String, dynamic> j) {
    return HeldCart(
      id: (j['id'] ?? '').toString(),
      label: (j['label'] ?? '').toString(),
      createdAt: DateTime.tryParse(j['createdAt']?.toString() ?? '') ?? DateTime.now(),
      lines: (j['lines'] as List<dynamic>?)
              ?.map((item) => CartLine.fromJson(item as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }
}

class SaleItemRecord {
  final int productId;
  final String productName;
  final double quantity;
  final double unitPrice;
  final double lineTotal;

  const SaleItemRecord({
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.unitPrice,
    required this.lineTotal,
  });

  bool get isStoneProcessed {
    final lower = productName.toLowerCase();

    // Faqat xaridor talabiga ko'ra toshga ishlov berilgan / kesilgan mahsulotlar
    if (lower.contains('kesishga berildi') ||
        lower.contains('kesib berildi') ||
        lower.contains('kesilgan tosh') ||
        lower.contains('kesilgan kafel') ||
        lower.contains('kesilgan plita') ||
        lower.contains('maxsus razmer') ||
        lower.contains('ishlov berilgan tosh')) {
      return true;
    }

    // Qavs ichidagi maxsus razmer/kesish parametrlari: [120 sm × 60 sm], [1.2×0.6m (4 dona)]
    // Lekin [1-sort], [1.5-sort], [2-sort], [oliy], dona/pachka yoki oddiy xizmatlar kirmaydi!
    final matches = RegExp(r'\[(.*?)\]').allMatches(productName);
    for (final m in matches) {
      final inside = (m.group(1) ?? '').toLowerCase();
      if (inside.contains('sort')) continue;
      if (inside.contains('kesish') ||
          inside.contains('kesib') ||
          inside.contains('kesil')) {
        return true;
      }
      if (RegExp(r'\d+(\.\d+)?\s*[×xX*]\s*\d+').hasMatch(inside)) {
        return true;
      }
    }
    return false;
  }

  bool get isCut => isStoneProcessed;

  factory SaleItemRecord.fromJson(Map<String, dynamic> j) => SaleItemRecord(
        productId: (j['product_id'] as num?)?.toInt() ?? 0,
        productName: (j['product_name'] ?? '').toString(),
        quantity: parseNum(j['quantity']),
        unitPrice: parseNum(j['unit_price']),
        lineTotal: parseNum(j['line_total']),
      );
}

class Customer {
  final int id;
  final String name;
  final String? phone;
  final String? passport;
  final String? photoUrl;
  final DateTime? createdAt;
  final double totalSpent;
  final double totalDebt;
  final int salesCount;
  /// Bloklangan mijozga savdo va buyurtma qilib bo'lmaydi
  final bool isBlocked;
  final String? blockedReason;
  final DateTime? blockedAt;
  final String? blockedByName;

  const Customer({
    required this.id,
    required this.name,
    this.phone,
    this.passport,
    this.photoUrl,
    this.createdAt,
    this.totalSpent = 0,
    this.totalDebt = 0,
    this.salesCount = 0,
    this.isBlocked = false,
    this.blockedReason,
    this.blockedAt,
    this.blockedByName,
  });

  factory Customer.fromJson(Map<String, dynamic> j) => Customer(
        id: (j['id'] as num?)?.toInt() ?? 0,
        name: (j['name'] as String?) ?? '',
        phone: j['phone'] as String?,
        passport: j['passport'] as String?,
        photoUrl: j['photo_url'] as String?,
        createdAt: parseDate(j['created_at']),
        totalSpent: parseNum(j['total_spent']),
        totalDebt: parseNum(j['total_debt']),
        salesCount: (j['sales_count'] as num?)?.toInt() ?? 0,
        isBlocked: j['is_blocked'] == true,
        blockedReason: j['blocked_reason'] as String?,
        blockedAt: parseDate(j['blocked_at']),
        blockedByName: j['blocked_by_name'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        if (phone != null && phone!.isNotEmpty) 'phone': phone,
        if (passport != null && passport!.isNotEmpty) 'passport': passport,
        if (photoUrl != null && photoUrl!.isNotEmpty) 'photo_url': photoUrl,
      };

  Customer copyWith({
    int? id,
    String? name,
    String? phone,
    String? passport,
    String? photoUrl,
    DateTime? createdAt,
    double? totalSpent,
    double? totalDebt,
    int? salesCount,
    bool? isBlocked,
    String? blockedReason,
    DateTime? blockedAt,
    String? blockedByName,
  }) =>
      Customer(
        id: id ?? this.id,
        name: name ?? this.name,
        phone: phone ?? this.phone,
        passport: passport ?? this.passport,
        photoUrl: photoUrl ?? this.photoUrl,
        createdAt: createdAt ?? this.createdAt,
        totalSpent: totalSpent ?? this.totalSpent,
        totalDebt: totalDebt ?? this.totalDebt,
        salesCount: salesCount ?? this.salesCount,
        isBlocked: isBlocked ?? this.isBlocked,
        blockedReason: blockedReason ?? this.blockedReason,
        blockedAt: blockedAt ?? this.blockedAt,
        blockedByName: blockedByName ?? this.blockedByName,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Customer && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

class SaleResult {
  final int id;
  final double total;
  final double paid;
  final double debt;
  final double? currencyRate;
  final double? paidUzs;
  final double? paidUsd;
  final String status; // 'completed' | 'order' | 'cancelled'
  final String? note;
  final int? customerId;
  final String? customerName;
  final String? customerPhone;
  final String? customerPassport;
  final String? customerPhotoUrl;
  final int? cashierId;
  final String? cashierName;
  final String? paymentMethod;
  final DateTime? createdAt;
  final String? receivedByName;
  final String? receivedByPhone;
  final String? deliveryType; // 'pickup' | 'delivery'
  final String? receiverDocOrCar;
  final String? fulfilledByName;
  final DateTime? fulfilledAt;
  final List<SaleItemRecord> items;

  /// Mijozga muvaffaqiyatli yuborilgan qarz eslatmalari soni (SMS ketmay qolganlari hisoblanmaydi).
  final int reminderCount;
  final DateTime? lastReminderAt;

  bool get isOrder => status == 'order';

  /// Bekor qilingan chek: qatorlari saqlanadi, lekin hisob-kitobga kirmaydi.
  bool get isCancelled => status == 'cancelled';

  /// Kurs berilmagan savdolarda server avval 1 yozgan: bu haqiqiy kurs emas,
  /// chekda dollar qatori chiqmasligi kerak.
  static double? _realRate(double? rate) =>
      rate != null && rate > 1 ? rate : null;

  /// Kassada belgilash mumkin bo'lgan eng uzoq qaytarish muddati.
  static const maxReturnDays = 365;

  /// Chekda chop etilgan qaytarish muddati (izohda bo'lmasa 14 kun).
  int get returnDays {
    if (note != null && note!.isNotEmpty) {
      final m = RegExp(r'\[Qaytarish:\s*(\d+)\s*kun\]', caseSensitive: false)
          .firstMatch(note!);
      if (m != null) {
        final d = int.tryParse(m.group(1)!);
        if (d != null && d > 0) return d.clamp(1, maxReturnDays);
      }
    }
    return 14;
  }

  DateTime get returnDeadline {
    final base = createdAt ?? DateTime.now();
    return base.add(Duration(days: returnDays));
  }

  /// Savdodan beri o'tgan kalendar kunlar.
  int get daysSinceSale {
    final now = DateTime.now();
    final c = createdAt ?? now;
    return DateTime.utc(now.year, now.month, now.day)
        .difference(DateTime.utc(c.year, c.month, c.day))
        .inDays;
  }

  /// Chekdagi "... gacha" sanasining oxirigacha qaytarish mumkin.
  bool get isReturnExpired => daysSinceSale > returnDays;

  DateTime? get debtDueDate {
    if (note != null && note!.isNotEmpty) {
      final m = RegExp(r'\[Nasiya muddati:\s*(\d{2}\.\d{2}\.\d{4})\]',
              caseSensitive: false)
          .firstMatch(note!);
      if (m != null) {
        final parts = m.group(1)!.split('.');
        if (parts.length == 3) {
          final d = int.tryParse(parts[0]);
          final mth = int.tryParse(parts[1]);
          final y = int.tryParse(parts[2]);
          if (d != null && mth != null && y != null) {
            return DateTime(y, mth, d);
          }
        }
      }
    }
    return null;
  }

  String? get bankAccount {
    if (note != null && note!.isNotEmpty) {
      final m = RegExp(r'\[Hisob:\s*([^\]]+)\]', caseSensitive: false)
          .firstMatch(note!);
      if (m != null) {
        return m.group(1)!.trim();
      }
    }
    return null;
  }

  DateTime? get orderDeliveryDate {
    if (note != null && note!.isNotEmpty) {
      final m = RegExp(r'\[Topshirish sanasi:\s*(\d{2}\.\d{2}\.\d{4})\]',
              caseSensitive: false)
          .firstMatch(note!);
      if (m != null) {
        final parts = m.group(1)!.split('.');
        if (parts.length == 3) {
          final d = int.tryParse(parts[0]);
          final mth = int.tryParse(parts[1]);
          final y = int.tryParse(parts[2]);
          if (d != null && mth != null && y != null) {
            return DateTime(y, mth, d);
          }
        }
      }
    }
    return null;
  }

  String? get orderDeliveryType {
    if (note != null && note!.isNotEmpty) {
      final m = RegExp(r'\[Topshirish turi:\s*([^\]]+)\]', caseSensitive: false)
          .firstMatch(note!);
      if (m != null) {
        return m.group(1)!.trim();
      }
    }
    if (deliveryType == 'delivery') return 'Yetkazib berish';
    if (deliveryType == 'pickup') return 'Olib ketish';
    return null;
  }

  String? get discountText {
    if (note != null && note!.isNotEmpty) {
      final m = RegExp(r'\[Chegirma:\s*([^\]]+)\]', caseSensitive: false)
          .firstMatch(note!);
      if (m != null) {
        return m.group(1)!.trim();
      }
    }
    return null;
  }

  static final RegExp _cancelRe = RegExp(
      r'\[(?:Buyurtma bekor qilindi|Bekor qilindi):\s*(.*?)\s*\((\d{2}\.\d{2}\.\d{4})\)\s*(?:[—-]\s*sabab:\s*([^\]]*))?\]');

  /// Chekni kim bekor qilgani (izohdan)
  String? get cancelledBy => note == null ? null : _cancelRe.firstMatch(note!)?.group(1)?.trim();

  /// Bekor qilingan sana (dd.mm.yyyy)
  String? get cancelledOn => note == null ? null : _cancelRe.firstMatch(note!)?.group(2);

  /// Bekor qilish sababi
  String? get cancelReason {
    final r = note == null ? null : _cancelRe.firstMatch(note!)?.group(3)?.trim();
    return (r == null || r.isEmpty) ? null : r;
  }

  /// Bekor qilinishidan oldingi chek summasi (qatorlar yig'indisi)
  double get itemsTotal => items.fold<double>(0, (a, it) => a + it.lineTotal);

  /// Chegirma (aksiya) summasi raqamda — izohdagi "[Chegirma: 43 200 so'm]" dan
  double get discountAmount {
    final t = discountText;
    if (t == null) return 0;
    return double.tryParse(t.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
  }

  static final RegExp _serviceFeeRe =
      RegExp(r'\[Xizmat\s*\(([^)]*)\):\s*\+?([^\]]+)\]', caseSensitive: false);

  /// Sotuvga qo'shilgan xizmat haqi nomi, masalan "Xizmat (Kesish)"
  String? get serviceFeeLabel {
    final m = note == null ? null : _serviceFeeRe.firstMatch(note!);
    if (m == null) return null;
    final name = m.group(1)?.trim() ?? '';
    return name.isEmpty ? 'Xizmat' : 'Xizmat ($name)';
  }

  /// Sotuvga qo'shilgan xizmat haqi summasi raqamda
  double get serviceFeeAmount {
    final m = note == null ? null : _serviceFeeRe.firstMatch(note!);
    if (m == null) return 0;
    return double.tryParse(m.group(2)!.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
  }

  /// Sotuvga qo'shilgan xizmat haqi summasi (matn, masalan "50 000 so'm")
  String? get serviceFeeText {
    final m = note == null ? null : _serviceFeeRe.firstMatch(note!);
    final v = m?.group(2)?.trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  String? get cleanNote {
    if (note == null) return null;
    var cleaned = note!
        .replaceAll(
            RegExp(r'\[Qaytarish:\s*\d+\s*kun\]\s*', caseSensitive: false), '')
        .replaceAll(
            RegExp(r'\[Nasiya muddati:\s*\d{2}\.\d{2}\.\d{4}\]\s*',
                caseSensitive: false),
            '')
        .replaceAll(
            RegExp(r'\[Topshirish sanasi:\s*\d{2}\.\d{2}\.\d{4}\]\s*',
                caseSensitive: false),
            '')
        .replaceAll(
            RegExp(r'\[Topshirish turi:\s*[^\]]+\]\s*', caseSensitive: false),
            '')
        .replaceAll(
            RegExp(r'\[Chegirma:\s*[^\]]+\]\s*', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Hisob:\s*[^\]]+\]\s*', caseSensitive: false), '')
        .trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  const SaleResult({
    required this.id,
    required this.total,
    required this.paid,
    required this.debt,
    this.currencyRate,
    this.paidUzs,
    this.paidUsd,
    this.status = 'completed',
    this.note,
    this.customerId,
    this.customerName,
    this.customerPhone,
    this.customerPassport,
    this.customerPhotoUrl,
    this.cashierId,
    this.cashierName,
    this.paymentMethod,
    this.createdAt,
    this.receivedByName,
    this.receivedByPhone,
    this.deliveryType,
    this.receiverDocOrCar,
    this.fulfilledByName,
    this.fulfilledAt,
    this.items = const [],
    this.reminderCount = 0,
    this.lastReminderAt,
  });

  SaleResult copyWith({
    int? id,
    double? total,
    double? paid,
    double? debt,
    double? currencyRate,
    double? paidUzs,
    double? paidUsd,
    String? status,
    String? note,
    int? customerId,
    String? customerName,
    String? customerPhone,
    String? customerPassport,
    String? customerPhotoUrl,
    int? cashierId,
    String? cashierName,
    String? paymentMethod,
    DateTime? createdAt,
    String? receivedByName,
    String? receivedByPhone,
    String? deliveryType,
    String? receiverDocOrCar,
    String? fulfilledByName,
    DateTime? fulfilledAt,
    List<SaleItemRecord>? items,
    int? reminderCount,
    DateTime? lastReminderAt,
  }) =>
      SaleResult(
        id: id ?? this.id,
        total: total ?? this.total,
        paid: paid ?? this.paid,
        debt: debt ?? this.debt,
        currencyRate: currencyRate ?? this.currencyRate,
        paidUzs: paidUzs ?? this.paidUzs,
        paidUsd: paidUsd ?? this.paidUsd,
        status: status ?? this.status,
        note: note ?? this.note,
        customerId: customerId ?? this.customerId,
        customerName: customerName ?? this.customerName,
        customerPhone: customerPhone ?? this.customerPhone,
        customerPassport: customerPassport ?? this.customerPassport,
        customerPhotoUrl: customerPhotoUrl ?? this.customerPhotoUrl,
        cashierId: cashierId ?? this.cashierId,
        cashierName: cashierName ?? this.cashierName,
        paymentMethod: paymentMethod ?? this.paymentMethod,
        createdAt: createdAt ?? this.createdAt,
        receivedByName: receivedByName ?? this.receivedByName,
        receivedByPhone: receivedByPhone ?? this.receivedByPhone,
        deliveryType: deliveryType ?? this.deliveryType,
        receiverDocOrCar: receiverDocOrCar ?? this.receiverDocOrCar,
        fulfilledByName: fulfilledByName ?? this.fulfilledByName,
        fulfilledAt: fulfilledAt ?? this.fulfilledAt,
        items: items ?? this.items,
        reminderCount: reminderCount ?? this.reminderCount,
        lastReminderAt: lastReminderAt ?? this.lastReminderAt,
      );

  factory SaleResult.fromJson(Map<String, dynamic> j) {
    final cust = j['customer'] as Map<String, dynamic>?;
    final itemsRaw = j['items'] as List<dynamic>?;
    return SaleResult(
      id: (j['id'] as num?)?.toInt() ?? 0,
      total: parseNum(j['total']),
      paid: parseNum(j['paid']),
      debt: parseNum(j['debt']),
      currencyRate: _realRate(parseNumOrNull(j['currency_rate'])),
      paidUzs: parseNumOrNull(j['paid_uzs']),
      paidUsd: parseNumOrNull(j['paid_usd']),
      status: (j['status'] as String?) ?? 'completed',
      note: j['note'] as String?,
      customerId: cust != null
          ? (cust['id'] as num?)?.toInt()
          : (j['customer_id'] as num?)?.toInt(),
      customerName: cust != null
          ? (cust['name'] as String?)
          : (j['customer_name'] as String?),
      customerPhone: cust != null
          ? (cust['phone'] as String?)
          : (j['customer_phone'] as String?),
      customerPassport: cust != null
          ? (cust['passport'] as String?)
          : (j['customer_passport'] as String?),
      customerPhotoUrl: cust != null
          ? (cust['photo_url'] as String?)
          : (j['customer_photo_url'] as String?),
      cashierId: (j['cashier_id'] as num?)?.toInt(),
      cashierName: j['cashier_name'] as String?,
      paymentMethod: (j['payment_method'] as String?) ?? 'cash',
      createdAt: parseDate(j['created_at']),
      receivedByName: j['received_by_name'] as String?,
      receivedByPhone: j['received_by_phone'] as String?,
      deliveryType: j['delivery_type'] as String?,
      receiverDocOrCar: j['receiver_doc_or_car'] as String?,
      fulfilledByName: j['fulfilled_by_name'] as String?,
      fulfilledAt: parseDate(j['fulfilled_at']),
      reminderCount: (j['reminder_count'] as num?)?.toInt() ?? 0,
      lastReminderAt: parseDate(j['last_reminder_at']),
      items: itemsRaw != null
          ? itemsRaw
              .map((e) => SaleItemRecord.fromJson(e as Map<String, dynamic>))
              .toList()
          : const [],
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SaleResult && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

/// Xarid qarzi bo'yicha bitta to'lov
class PurchasePaymentRecord {
  final int id;
  final double amount;
  final String method; // cash / bank / card
  final String? createdByName;
  final DateTime createdAt;

  const PurchasePaymentRecord({
    required this.id,
    required this.amount,
    required this.method,
    this.createdByName,
    required this.createdAt,
  });

  factory PurchasePaymentRecord.fromJson(Map<String, dynamic> j) => PurchasePaymentRecord(
        id: (j['id'] as num?)?.toInt() ?? 0,
        amount: parseNum(j['amount']),
        method: (j['method'] ?? 'cash').toString(),
        createdByName: j['created_by_name'] as String?,
        createdAt: parseDate(j['created_at']) ?? DateTime.now(),
      );
}

class StockMovementRecord {
  final int id;
  final int productId;
  final String? productName;
  final double qtyDelta;
  final String kind;
  final String? note;
  final String? createdByName;
  final double? unitCost;
  final DateTime createdAt;
  // Xarid to'lovi
  final double? totalCost;
  final String? supplier;
  final String? paymentMethod; // cash / debt / bank / card
  final double? paidAmount;
  final double? debt;
  final DateTime? dueDate;
  final List<PurchasePaymentRecord> payments;

  const StockMovementRecord({
    required this.id,
    required this.productId,
    this.productName,
    required this.qtyDelta,
    required this.kind,
    this.note,
    this.createdByName,
    this.unitCost,
    required this.createdAt,
    this.totalCost,
    this.supplier,
    this.paymentMethod,
    this.paidAmount,
    this.debt,
    this.dueDate,
    this.payments = const [],
  });

  bool get isDebtPurchase => paymentMethod == 'debt';
  bool get hasOpenDebt => (debt ?? 0) > 0.009;

  StockMovementRecord copyWith({
    double? qtyDelta,
    String? note,
    double? unitCost,
    double? totalCost,
    String? supplier,
    String? paymentMethod,
    double? paidAmount,
    double? debt,
    DateTime? dueDate,
    List<PurchasePaymentRecord>? payments,
  }) =>
      StockMovementRecord(
        id: id,
        productId: productId,
        productName: productName,
        qtyDelta: qtyDelta ?? this.qtyDelta,
        kind: kind,
        note: note ?? this.note,
        createdByName: createdByName,
        unitCost: unitCost ?? this.unitCost,
        createdAt: createdAt,
        totalCost: totalCost ?? this.totalCost,
        supplier: supplier ?? this.supplier,
        paymentMethod: paymentMethod ?? this.paymentMethod,
        paidAmount: paidAmount ?? this.paidAmount,
        debt: debt ?? this.debt,
        dueDate: dueDate ?? this.dueDate,
        payments: payments ?? this.payments,
      );

  factory StockMovementRecord.fromJson(Map<String, dynamic> j) =>
      StockMovementRecord(
        id: (j['id'] as num?)?.toInt() ?? 0,
        productId: (j['product_id'] as num?)?.toInt() ?? 0,
        productName: j['product_name'] as String?,
        qtyDelta: parseNum(j['qty_delta']),
        kind: (j['kind'] ?? '').toString(),
        note: j['note'] as String?,
        createdByName: j['created_by_name'] as String?,
        unitCost: j['unit_cost'] != null ? parseNum(j['unit_cost']) : null,
        createdAt: parseDate(j['created_at']) ?? DateTime.now(),
        totalCost: j['total_cost'] != null ? parseNum(j['total_cost']) : null,
        supplier: j['supplier'] as String?,
        paymentMethod: j['payment_method'] as String?,
        paidAmount: j['paid_amount'] != null ? parseNum(j['paid_amount']) : null,
        debt: j['debt'] != null ? parseNum(j['debt']) : null,
        dueDate: parseDate(j['due_date']),
        payments: [
          for (final p in (j['payments'] as List? ?? const []))
            PurchasePaymentRecord.fromJson(Map<String, dynamic>.from(p as Map)),
        ],
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StockMovementRecord &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;
}

class FinanceSummary {
  final double revenue,
      cashCollected,
      cogs,
      grossProfit,
      expenses,
      netProfit,
      receivables,
      stockValue,
      stockCostValue,
      refunds;

  /// Tannarx ko'rish ruxsati yo'q: server tannarx va foydani bermagan (kartalar yashiriladi)
  final bool costHidden;

  const FinanceSummary({
    required this.revenue,
    required this.cashCollected,
    required this.cogs,
    required this.grossProfit,
    required this.expenses,
    required this.netProfit,
    required this.receivables,
    this.stockValue = 0,
    this.stockCostValue = 0,
    this.refunds = 0,
    this.costHidden = false,
  });

  factory FinanceSummary.fromJson(Map<String, dynamic> j) => FinanceSummary(
        revenue: parseNum(j['revenue']),
        cashCollected: parseNum(j['cash_collected']),
        cogs: parseNum(j['cogs']),
        grossProfit: parseNum(j['gross_profit']),
        expenses: parseNum(j['expenses']),
        netProfit: parseNum(j['net_profit']),
        receivables: parseNum(j['receivables']),
        refunds: parseNum(j['refunds']),
        stockValue: parseNum(j['stock_value']),
        stockCostValue: parseNum(j['stock_cost_value']),
        costHidden: j['cost_hidden'] == true,
      );
}

class FinanceTransaction {
  final int id;
  final String type; // 'income' | 'expense'
  final String category;
  final double amount;
  final String paymentMethod; // 'cash' | 'card' | 'bank'
  final String? note;
  final DateTime date;
  final String? createdByName;

  /// 'expense' — qo'lda kiritilgan kirim/chiqim (admin o'chira oladi),
  /// 'refund' — mijozga qaytarilgan pul, 'payment' — chek to'lovi
  final String? source;

  const FinanceTransaction({
    required this.id,
    required this.type,
    required this.category,
    required this.amount,
    this.paymentMethod = 'cash',
    this.note,
    required this.date,
    this.createdByName,
    this.source,
  });

  bool get isIncome => type == 'income';
  bool get isExpense => type == 'expense';
  bool get isManual => source == 'expense';

  factory FinanceTransaction.fromJson(Map<String, dynamic> j) =>
      FinanceTransaction(
        id: (j['id'] as num?)?.toInt() ?? 0,
        type: (j['type'] ?? 'expense').toString(),
        category: (j['category'] ?? '').toString(),
        amount: parseNum(j['amount']),
        paymentMethod: (j['payment_method'] ?? 'cash').toString(),
        note: j['note']?.toString(),
        date: parseDate(j['date']) ?? DateTime.now(),
        createdByName: j['created_by_name']?.toString(),
        source: j['source']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'type': type,
        'category': category,
        'amount': amount,
        'payment_method': paymentMethod,
        'note': note,
        'date': date.toIso8601String(),
      };
}

class MonthStats {
  final String monthName;
  final int year;
  final double revenue;
  final double expenses;
  final double cogs;
  final double operationalExpenses;
  final double netProfit;
  final int salesCount;

  const MonthStats({
    required this.monthName,
    required this.year,
    required this.revenue,
    required this.expenses,
    this.cogs = 0,
    this.operationalExpenses = 0,
    required this.netProfit,
    required this.salesCount,
  });

  factory MonthStats.fromJson(Map<String, dynamic> j) => MonthStats(
        monthName: (j['month_name'] ?? '').toString(),
        year: (j['year'] as num?)?.toInt() ?? DateTime.now().year,
        revenue: parseNum(j['revenue']),
        expenses: parseNum(j['expenses']),
        cogs: parseNum(j['cogs']),
        operationalExpenses: parseNum(j['operational_expenses']),
        netProfit: parseNum(j['net_profit']),
        salesCount: (j['sales_count'] as num?)?.toInt() ?? 0,
      );
}

class MonthlyComparison {
  final MonthStats current;
  final MonthStats previous;
  final double revenueGrowthPercent;
  final double expenseGrowthPercent;
  final double netProfitGrowthPercent;

  const MonthlyComparison({
    required this.current,
    required this.previous,
    required this.revenueGrowthPercent,
    required this.expenseGrowthPercent,
    required this.netProfitGrowthPercent,
  });

  factory MonthlyComparison.fromJson(Map<String, dynamic> j) =>
      MonthlyComparison(
        current:
            MonthStats.fromJson(j['current'] as Map<String, dynamic>? ?? {}),
        previous:
            MonthStats.fromJson(j['previous'] as Map<String, dynamic>? ?? {}),
        revenueGrowthPercent: parseNum(j['revenue_growth_percent']),
        expenseGrowthPercent: parseNum(j['expense_growth_percent']),
        netProfitGrowthPercent: parseNum(j['net_profit_growth_percent']),
      );
}

class RevenueBreakdownItem {
  final String category;
  final double amount;
  final double profit;
  final double percentage;
  final int count;
  final String colorHex;
  final String searchText;
  final String productCode;

  const RevenueBreakdownItem({
    required this.category,
    required this.amount,
    this.profit = 0,
    required this.percentage,
    required this.count,
    this.colorHex = '#10B981',
    this.searchText = '',
    this.productCode = '',
  });

  factory RevenueBreakdownItem.fromJson(Map<String, dynamic> j) =>
      RevenueBreakdownItem(
        category: (j['category'] ?? '').toString(),
        amount: parseNum(j['amount']),
        profit: parseNum(j['profit']),
        percentage: parseNum(j['percentage']),
        count: (j['count'] as num?)?.toInt() ?? 0,
        colorHex: (j['color_hex'] ?? '#10B981').toString(),
        searchText: (j['search_text'] ?? '').toString(),
        productCode: (j['product_code'] ?? '').toString(),
      );
}

class ProductionTask {
  final int id;
  final int productId;
  final String productName;
  final String unit;
  final int assignedTo;
  final String workerName;
  final double planned;
  final double produced;
  final double waste; // chiqindi / brak
  final String status; // open | pending_approval | done
  final int? approvedBy;
  final DateTime? approvedAt;
  final String? note;
  final int? orderId;
  final double? cutLength;
  final double? cutWidth;
  final int? cutPieces;
  final String? cutSpec;

  const ProductionTask({
    required this.id,
    required this.productId,
    required this.productName,
    required this.unit,
    required this.assignedTo,
    required this.workerName,
    required this.planned,
    required this.produced,
    this.waste = 0,
    required this.status,
    this.approvedBy,
    this.approvedAt,
    this.note,
    this.orderId,
    this.cutLength,
    this.cutWidth,
    this.cutPieces,
    this.cutSpec,
  });

  bool get isDone => status == 'done';
  bool get isPendingApproval => status == 'pending_approval';
  bool get isRejected => status == 'rejected';
  bool get isOpen => status == 'open';

  factory ProductionTask.fromJson(Map<String, dynamic> j) => ProductionTask(
        id: (j['id'] as num?)?.toInt() ?? 0,
        productId: (j['product_id'] as num?)?.toInt() ?? 0,
        productName: (j['product_name'] ?? '').toString(),
        unit: (j['unit'] ?? 'm²').toString(),
        assignedTo: (j['assigned_to'] as num?)?.toInt() ?? 0,
        workerName: (j['worker_name'] ?? 'Ishchi').toString(),
        planned: parseNum(j['planned_qty'] ?? j['planned']),
        produced: parseNum(j['produced_qty'] ?? j['produced']),
        waste: parseNum(j['waste_qty'] ?? j['waste']),
        status: (j['status'] ?? 'open').toString(),
        approvedBy: (j['approved_by'] as num?)?.toInt(),
        approvedAt: parseDate(j['approved_at']),
        note: j['note']?.toString(),
        orderId: (j['order_id'] as num?)?.toInt(),
        cutLength: parseNumOrNull(j['cut_length']),
        cutWidth: parseNumOrNull(j['cut_width']),
        cutPieces: (j['cut_pieces'] as num?)?.toInt(),
        cutSpec: j['cut_spec']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'product_id': productId,
        'product_name': productName,
        'unit': unit,
        'assigned_to': assignedTo,
        'worker_name': workerName,
        'planned_qty': planned,
        'produced_qty': produced,
        'waste_qty': waste,
        'status': status,
        if (approvedBy != null) 'approved_by': approvedBy,
        if (approvedAt != null) 'approved_at': approvedAt!.toIso8601String(),
        if (note != null) 'note': note,
        if (orderId != null) 'order_id': orderId,
        if (cutLength != null) 'cut_length': cutLength,
        if (cutWidth != null) 'cut_width': cutWidth,
        if (cutPieces != null) 'cut_pieces': cutPieces,
        if (cutSpec != null) 'cut_spec': cutSpec,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProductionTask &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;
}

class AppNotification {
  final int id;
  final String title;
  final String message;
  final String kind; // warning | payment | sale | production | system
  final bool isRead;
  final DateTime createdAt;

  const AppNotification({
    required this.id,
    required this.title,
    required this.message,
    required this.kind,
    required this.isRead,
    required this.createdAt,
  });

  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
        id: (j['id'] as num?)?.toInt() ?? 0,
        title: (j['title'] ?? '').toString(),
        message: (j['message'] ?? '').toString(),
        kind: (j['kind'] ?? 'system').toString(),
        isRead: j['is_read'] == true,
        createdAt: parseDate(j['created_at']) ?? DateTime.now(),
      );

  AppNotification copyWith({bool? isRead}) => AppNotification(
        id: id,
        title: title,
        message: message,
        kind: kind,
        isRead: isRead ?? this.isRead,
        createdAt: createdAt,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppNotification &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;
}

class DeliveryItem {
  final int? id;
  final int? productId;
  final String productName;
  final double quantity;
  final String unit;

  const DeliveryItem({
    this.id,
    this.productId,
    required this.productName,
    required this.quantity,
    this.unit = 'dona',
  });

  factory DeliveryItem.fromJson(Map<String, dynamic> j) => DeliveryItem(
        id: (j['id'] as num?)?.toInt(),
        productId: (j['product_id'] as num?)?.toInt(),
        productName: (j['product_name'] ?? '').toString(),
        quantity: parseNum(j['quantity']),
        unit: (j['unit'] ?? 'dona').toString(),
      );

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        if (productId != null) 'product_id': productId,
        'product_name': productName,
        'quantity': quantity,
        'unit': unit,
      };
}

class Delivery {
  final int id;
  final int? saleId;
  final int? driverId;
  final String vehicleNumber;
  final String vehicleModel;
  final String driverName;
  final String? driverPhone;
  final String recipientName;
  final String? recipientPhone;
  final String? destinationAddress;
  final double deliveryFee;
  final String feePayer; // 'customer', 'store', 'included'
  final String status; // 'loading', 'on_the_way', 'delivered', 'cancelled'
  final DateTime? dispatchTime;
  final DateTime? deliveredTime;
  final String? note;
  final DateTime createdAt;
  final List<DeliveryItem> items;

  const Delivery({
    required this.id,
    this.saleId,
    this.driverId,
    required this.vehicleNumber,
    this.vehicleModel = 'Labo',
    required this.driverName,
    this.driverPhone,
    required this.recipientName,
    this.recipientPhone,
    this.destinationAddress,
    this.deliveryFee = 0,
    this.feePayer = 'customer',
    this.status = 'loading',
    this.dispatchTime,
    this.deliveredTime,
    this.note,
    required this.createdAt,
    this.items = const [],
  });

  bool get isLoading => status == 'loading';
  bool get isOnTheWay => status == 'on_the_way';
  bool get isDelivered => status == 'delivered';
  bool get isCancelled => status == 'cancelled';

  String get statusLabel {
    switch (status) {
      case 'on_the_way':
        return 'Yo‘lda';
      case 'delivered':
        return 'Yetkazildi';
      case 'cancelled':
        return 'Bekor qilingan';
      default:
        return 'Yuklanmoqda';
    }
  }

  String get feePayerLabel {
    switch (feePayer) {
      case 'store':
        return 'Do‘kon hisobidan (Bepul)';
      case 'included':
        return 'Narx ichida';
      default:
        return 'Mijoz to‘laydi';
    }
  }

  factory Delivery.fromJson(Map<String, dynamic> j) => Delivery(
        id: (j['id'] as num?)?.toInt() ?? 0,
        saleId: (j['sale_id'] as num?)?.toInt(),
        driverId: (j['driver_id'] as num?)?.toInt(),
        vehicleNumber: (j['vehicle_number'] ?? '').toString(),
        vehicleModel: (j['vehicle_model'] ?? 'Labo').toString(),
        driverName: (j['driver_name'] ?? '').toString(),
        driverPhone: j['driver_phone']?.toString(),
        recipientName: (j['recipient_name'] ?? '').toString(),
        recipientPhone: j['recipient_phone']?.toString(),
        destinationAddress: j['destination_address']?.toString(),
        deliveryFee: parseNum(j['delivery_fee']),
        feePayer: (j['fee_payer'] ?? 'customer').toString(),
        status: (j['status'] ?? 'loading').toString(),
        dispatchTime: parseDate(j['dispatch_time']),
        deliveredTime: parseDate(j['delivered_time']),
        note: j['note']?.toString(),
        createdAt: parseDate(j['created_at']) ?? DateTime.now(),
        items: (j['items'] as List<dynamic>?)
                ?.map((e) => DeliveryItem.fromJson(e as Map<String, dynamic>))
                .toList() ??
            const [],
      );

  Map<String, dynamic> toJson() => {
        if (id > 0) 'id': id,
        if (saleId != null) 'sale_id': saleId,
        if (driverId != null) 'driver_id': driverId,
        'vehicle_number': vehicleNumber,
        'vehicle_model': vehicleModel,
        'driver_name': driverName,
        'driver_phone': driverPhone,
        'recipient_name': recipientName,
        'recipient_phone': recipientPhone,
        'destination_address': destinationAddress,
        'delivery_fee': deliveryFee,
        'fee_payer': feePayer,
        'status': status,
        if (dispatchTime != null)
          'dispatch_time': dispatchTime?.toIso8601String(),
        if (deliveredTime != null)
          'delivered_time': deliveredTime?.toIso8601String(),
        if (note != null) 'note': note,
        'items': items.map((i) => i.toJson()).toList(),
      };

  Delivery copyWith({
    int? id,
    int? saleId,
    int? driverId,
    String? vehicleNumber,
    String? vehicleModel,
    String? driverName,
    String? driverPhone,
    String? recipientName,
    String? recipientPhone,
    String? destinationAddress,
    double? deliveryFee,
    String? feePayer,
    String? status,
    DateTime? dispatchTime,
    DateTime? deliveredTime,
    String? note,
    DateTime? createdAt,
    List<DeliveryItem>? items,
  }) =>
      Delivery(
        id: id ?? this.id,
        saleId: saleId ?? this.saleId,
        driverId: driverId ?? this.driverId,
        vehicleNumber: vehicleNumber ?? this.vehicleNumber,
        vehicleModel: vehicleModel ?? this.vehicleModel,
        driverName: driverName ?? this.driverName,
        driverPhone: driverPhone ?? this.driverPhone,
        recipientName: recipientName ?? this.recipientName,
        recipientPhone: recipientPhone ?? this.recipientPhone,
        destinationAddress: destinationAddress ?? this.destinationAddress,
        deliveryFee: deliveryFee ?? this.deliveryFee,
        feePayer: feePayer ?? this.feePayer,
        status: status ?? this.status,
        dispatchTime: dispatchTime ?? this.dispatchTime,
        deliveredTime: deliveredTime ?? this.deliveredTime,
        note: note ?? this.note,
        createdAt: createdAt ?? this.createdAt,
        items: items ?? this.items,
      );
}
