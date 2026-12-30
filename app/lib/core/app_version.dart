/// Ilova versiyasi va yangilanishlar joyi.
///
/// Har yangi nashrda [build] bittaga oshiriladi (pubspec.yaml dagi +raqam bilan bir xil).
/// Ilova GitHub Releases'dagi eng oxirgi version.json bilan solishtiradi.
abstract final class AppVersion {
  static const int build = 10;
  static const String name = '0.1.10';

  /// Yangilanishlar joylanadigan GitHub ombori (ochiq)
  static const String repo = 'namunatoshmarkazintj-bit/stonex_erp';
  static const String windowsAsset = 'Stonex_ERP_Windows.zip';
  static const String androidAsset = 'Stonex_ERP.apk';
  static const String windowsExe = 'stonex_erp.exe';
}
