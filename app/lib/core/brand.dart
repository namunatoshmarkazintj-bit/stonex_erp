/// Brend sozlamalari: NTJ — Namuna Tosh Jilo.
///
/// Namuna Kafel va NTJ bitta kodni ishlatadi; ikkala ombor orasida faqat shu fayl
/// (va app_version.dart, platforma papkalari) farq qiladi.
class Brand {
  static const String id = 'ntj';

  // Nomlar
  static const String appTitle = 'NTJ — Namuna Tosh Jilo';
  static const String headline = 'NTJ';
  static const String tagline = 'Namuna Tosh Jilo';
  static const String upperName = 'NAMUNA TOSH JILO';
  static const String fullName = 'NTJ — NAMUNA TOSH JILO';
  static const String waybillName = 'NAMUNA TOSH JILO · NTJ ERP';

  // Rasmlar (fullLogoAsset bo'sh bo'lsa, kirish oynasida yozuvli logo chiqadi)
  static const String appIconAsset = 'assets/app_icon.png';
  static const String fullLogoAsset = '';

  // Server va lokal xotira (eski kalitlar: foydalanuvchilar hisobdan chiqib ketmaydi)
  static const String defaultApiUrl = 'https://stonex-erp-ppwx.onrender.com';
  static const String storageFolder = 'stonex_erp';
  static const String sessionPrefKey = 'stonex_erp_session_v3';
  static const String securityPrefKey = 'stonex_erp_security_v3';
  static const String workStatePrefix = 'stonex_work_state_user_';
  static const String cachePrefix = 'stonex_cache_';
  static const String deviceKeyPref = 'stonex_device_mk_v1';

  // Korxona rekvizitlari (Sozlamalarda o'zgartirilmaguncha)
  static const String companyName = 'NTJ — NAMUNA TOSH JILO';
  static const String companyShortName = 'Namuna Tosh Jilo';
  static const String companyBusinessType = 'Tabiiy tosh va granit markazi';
  static const String companyAddress = 'Namuna MFY, Sokin ko‘cha, 11-uy';
  static const List<String> companyPhones = [
    '+998 (90) 588-66-99',
    '+998 (50) 588-66-99',
    '+998 (50) 700-06-06',
  ];

  // Mahsulot QR yorlig'i
  static const String qrLabelTitle = 'NTM ERP';
  static const String qrLabelBrand = 'NTM MARBLE';

  // Chek
  static const String receiptQrPrefix = 'NTJ';
  static const bool receiptShowsUsd = true;
  static const bool rawPosReceipt = false; // Xprinter drayveri orqali (PDF)
  static const int receiptLogoHtml58 = 105;
  static const int receiptLogoHtml80 = 135;
  static const double receiptLogoPdf58 = 70;
  static const double receiptLogoPdf80 = 92;

  // Dollar (USD): kurs belgisi, kassada dollarda to'lash, narxni dollarda kiritish
  static const bool usesUsd = true;

  // Bo'limlar
  static const bool studioEnabled = true; // AI Reklama Studio
}
