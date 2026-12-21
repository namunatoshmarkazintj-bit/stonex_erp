import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../core/app_version.dart';

/// GitHub Releases'dagi eng oxirgi nashr haqida (version.json).
class UpdateInfo {
  const UpdateInfo({
    required this.build,
    required this.version,
    required this.tag,
    this.notes = '',
  });

  final int build;
  final String version;
  final String tag;
  final String notes;

  factory UpdateInfo.fromJson(Map<String, dynamic> j) => UpdateInfo(
        build: (j['build'] as num).toInt(),
        version: (j['version'] ?? '').toString(),
        tag: (j['tag'] ?? '').toString(),
        notes: (j['notes'] ?? '').toString(),
      );

  bool get isNewer => build > AppVersion.build;

  String assetUrl(String asset) =>
      'https://github.com/${AppVersion.repo}/releases/download/$tag/$asset';
}

/// Dastur ichidan yangilanish: tekshirish, yuklab olish va o'rnatish.
///
/// * Windows: yangi papka arxivi yuklanadi, kichik yordamchi skript ilova yopilgach
///   fayllarni almashtirib, ilovani qayta ochadi (ma'lumotlar AppData'da, tegilmaydi).
/// * Android: APK yuklanadi va Android'ning «O'rnatish» oynasi ochiladi.
/// * Veb: sayt doim oxirgi versiyada, yangilash kerak emas.
class AppUpdater {
  AppUpdater._();
  static final instance = AppUpdater._();

  /// main() dagi buyruq qatori argumentlari (masalan --studio), qayta ochishda kerak.
  static List<String> launchArgs = const [];

  static const _channel = MethodChannel('app.updater');
  static const _latestJson = 'version.json';

  bool _promptedThisSession = false;

  static bool get isSupported {
    if (kIsWeb) return false;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return false;
    return Platform.isWindows || Platform.isAndroid;
  }

  String get _asset =>
      Platform.isWindows ? AppVersion.windowsAsset : AppVersion.androidAsset;

  /// Eng oxirgi nashr (yangisi bo'lmasa ham qaytaradi). Internet yo'q bo'lsa xato.
  Future<UpdateInfo> latest({http.Client? client}) async {
    final c = client ?? http.Client();
    try {
      final res = await c
          .get(Uri.parse(
              'https://github.com/${AppVersion.repo}/releases/latest/download/$_latestJson'))
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 404) {
        throw const UpdateException(
            'Hali birorta ham yangilanish joylanmagan.');
      }
      if (res.statusCode != 200) {
        throw UpdateException(
            'Yangilanishni tekshirib bo‘lmadi (${res.statusCode}).');
      }
      return UpdateInfo.fromJson(
          jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>);
    } on UpdateException {
      rethrow;
    } on TimeoutException {
      throw const UpdateException(
          'Internet sekin: yangilanishni tekshirib bo‘lmadi.');
    } on SocketException {
      throw const UpdateException(
          'Internet yo‘q: yangilanishni tekshirib bo‘lmadi.');
    } finally {
      if (client == null) c.close();
    }
  }

  /// Faylni bo'laklab yuklab oladi, [onProgress] 0..1.
  Future<File> download(
      UpdateInfo info, void Function(double) onProgress) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    final file = File('${dir.path}/$_asset');
    final client = http.Client();
    try {
      final res = await client
          .send(http.Request('GET', Uri.parse(info.assetUrl(_asset))));
      if (res.statusCode != 200) {
        throw UpdateException(
            'Yangi versiyani yuklab bo‘lmadi (${res.statusCode}).');
      }
      final total = res.contentLength ?? 0;
      var got = 0;
      final sink = file.openWrite();
      await for (final chunk
          in res.stream.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) onProgress(got / total);
      }
      await sink.close();
      if (total > 0 && got != total) {
        throw const UpdateException(
            'Yuklab olish uzilib qoldi. Qayta urinib ko‘ring.');
      }
      return file;
    } on TimeoutException {
      throw const UpdateException('Internet uzildi: yuklab olish to‘xtadi.');
    } on SocketException {
      throw const UpdateException('Internet uzildi: yuklab olish to‘xtadi.');
    } finally {
      client.close();
    }
  }

  /// Yuklangan faylni o'rnatadi. Windows'da ilova yopilib, yangisi ochiladi.
  Future<String> install(File file) async {
    if (Platform.isAndroid) {
      final r = await _channel
          .invokeMethod<String>('installApk', {'path': file.path});
      return r ?? 'started';
    }
    final exe = File(Platform.resolvedExecutable);
    final appDir = exe.parent.path;
    final script = File('${file.parent.path}/update.ps1');
    script.writeAsStringSync(_windowsScript, flush: true);
    // PowerShell'ni to'g'ridan-to'g'ri «detached» ochilsa, ba'zi kompyuterlarda konsolsiz
    // darhol yopilib qoladi; `cmd /c start` orqali ochilganda har doim ishlaydi.
    final ps = '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}'
        r'\System32\WindowsPowerShell\v1.0\powershell.exe';
    await Process.start(
      'cmd.exe',
      [
        '/c',
        'start',
        '""',
        '/min',
        ps,
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        script.path,
        '-ProcessId',
        '$pid',
        '-Zip',
        file.path,
        '-AppDir',
        appDir,
        '-Exe',
        exe.path,
        '-AppArgs',
        launchArgs.join(' '),
      ],
      mode: ProcessStartMode.detached,
    );
    // cmd «start» yangilash skriptini ishga tushirib bo'lishi uchun bir oz kutamiz
    await Future<void>.delayed(const Duration(milliseconds: 800));
    exit(0);
  }

  /// Ilova ochilganda bir marta jim tekshiradi; yangisi bo'lsa taklif qiladi.
  Future<void> checkOnStart(BuildContext context) async {
    if (!isSupported || _promptedThisSession) return;
    _promptedThisSession = true;
    try {
      final info = await latest();
      if (info.isNewer && context.mounted) {
        await showUpdateDialog(context, info);
      }
    } catch (_) {
      // Internet yo'q yoki nashr yo'q: ishga xalal bermaymiz
    }
  }

  /// Qo'lda tekshirish (sozlamalar yoki Namuna AI). Natija matnini qaytaradi.
  Future<String> checkManually(BuildContext context) async {
    if (!isSupported) {
      return kIsWeb
          ? 'Veb versiya doim eng oxirgi holatda, yangilash shart emas.'
          : 'Bu qurilmada dastur ichidan yangilash ishlamaydi.';
    }
    try {
      final info = await latest();
      if (!info.isNewer) {
        return 'Sizda eng oxirgi versiya o‘rnatilgan (${AppVersion.name}).';
      }
      if (context.mounted) await showUpdateDialog(context, info);
      return 'Yangi versiya ${info.version} topildi.';
    } on UpdateException catch (e) {
      return e.message;
    } catch (_) {
      return 'Yangilanishni tekshirib bo‘lmadi.';
    }
  }
}

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// «Yangi versiya bor» oynasi: yuklab olish jarayoni va o'rnatish.
Future<void> showUpdateDialog(BuildContext context, UpdateInfo info) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(info: info),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.info});
  final UpdateInfo info;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  double? _progress;
  bool _busy = false;
  String? _error;
  String? _status;

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
      _progress = 0;
      _status = 'Yuklab olinmoqda...';
    });
    try {
      final file = await AppUpdater.instance.download(
          widget.info, (p) => mounted ? setState(() => _progress = p) : null);
      if (!mounted) return;
      setState(() => _status = Platform.isWindows
          ? 'O‘rnatilmoqda: dastur yopilib, yangisi o‘zi ochiladi...'
          : 'O‘rnatish oynasi ochilmoqda...');
      final r = await AppUpdater.instance.install(file);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = r == 'need_permission'
            ? 'Bir martalik ruxsat kerak: ochilgan oynada «Ruxsat berish»ni yoqing, so‘ng qaytib «Yangilash»ni yana bosing.'
            : 'Android oynasida «O‘rnatish» tugmasini bosing.';
      });
    } on UpdateException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Yangilab bo‘lmadi: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.info;
    return AlertDialog(
      title: const Text('Yangi versiya bor'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Sizda: ${AppVersion.name}  →  Yangi: ${i.version}'),
            if (i.notes.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(i.notes, style: const TextStyle(fontSize: 13)),
            ],
            if (_progress != null) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(value: _progress == 0 ? null : _progress),
              const SizedBox(height: 6),
              Text(
                '${_status ?? ''} ${_progress! > 0 && _progress! < 1 ? '${(_progress! * 100).round()}%' : ''}',
                style: const TextStyle(fontSize: 12.5),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!,
                  style: const TextStyle(color: Colors.red, fontSize: 13)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Keyinroq'),
        ),
        FilledButton.icon(
          onPressed: _busy ? null : _start,
          icon: const Icon(Icons.system_update_alt_rounded, size: 18),
          label: Text(_error != null ? 'Qayta urinish' : 'Yangilash'),
        ),
      ],
    );
  }
}

/// Windows yordamchi skripti: ilova yopilishini kutadi, yangi fayllarni ustidan
/// ko'chiradi (sozlamalar va ma'lumotlar AppData'da, ularga tegmaydi) va qayta ochadi.
const _windowsScript = r'''
param([int]$ProcessId, [string]$Zip, [string]$AppDir, [string]$Exe, [string]$AppArgs)
$ErrorActionPreference = 'Stop'
$log = Join-Path (Split-Path $Zip) 'update.log'
try {
  Wait-Process -Id $ProcessId -Timeout 60 -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 800
  $tmp = Join-Path (Split-Path $Zip) 'new'
  if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
  Expand-Archive -Path $Zip -DestinationPath $tmp -Force
  $src = $tmp
  # Arxiv ichida bitta papka bo'lsa (ildizda fayl yo'q), o'sha papka ichidan olinadi
  $inner = @(Get-ChildItem $tmp -Directory)
  $rootFiles = @(Get-ChildItem $tmp -File)
  if ($rootFiles.Count -eq 0 -and $inner.Count -eq 1) { $src = $inner[0].FullName }
  robocopy $src $AppDir /E /R:5 /W:1 /NFL /NDL /NJH /NJS | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "robocopy xatosi $LASTEXITCODE" }
  "OK $(Get-Date)" | Out-File $log
} catch {
  "XATO $(Get-Date): $_" | Out-File $log
}
if ($AppArgs) { Start-Process -FilePath $Exe -ArgumentList $AppArgs } else { Start-Process -FilePath $Exe }
''';

/// Sozlamalar oynasi uchun: joriy versiya va «Yangilanishni tekshirish» tugmasi.
class AppUpdateTile extends StatefulWidget {
  const AppUpdateTile({super.key});

  @override
  State<AppUpdateTile> createState() => _AppUpdateTileState();
}

class _AppUpdateTileState extends State<AppUpdateTile> {
  bool _checking = false;
  String? _result;

  @override
  Widget build(BuildContext context) {
    final muted =
        Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: muted.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.system_update_alt_rounded, size: 20),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('Dastur versiyasi: ${AppVersion.name}',
                    style:
                        TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              ),
              TextButton(
                onPressed: _checking
                    ? null
                    : () async {
                        setState(() {
                          _checking = true;
                          _result = null;
                        });
                        final r =
                            await AppUpdater.instance.checkManually(context);
                        if (mounted) {
                          setState(() {
                            _checking = false;
                            _result = r;
                          });
                        }
                      },
                child: Text(_checking
                    ? 'Tekshirilmoqda...'
                    : 'Yangilanishni tekshirish'),
              ),
            ],
          ),
          if (_result != null)
            Padding(
              padding: const EdgeInsets.only(left: 30, top: 2),
              child:
                  Text(_result!, style: TextStyle(fontSize: 12, color: muted)),
            ),
        ],
      ),
    );
  }
}
