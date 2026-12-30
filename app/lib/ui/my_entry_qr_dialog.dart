import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/entry_qr.dart';
import '../core/theme.dart';
import '../data/repositories.dart';
import '../domain/models.dart';

/// Xodim telefonida: eshikdagi skanerga ko'rsatiladigan kirish QR kodi.
/// Kod har 15 soniyada yangilanadi va bir martalik — rasmga olib boshqaga yuborib bo'lmaydi.
class MyEntryQrDialog extends StatefulWidget {
  final AppUser user;
  const MyEntryQrDialog({super.key, required this.user});

  static Future<void> show(BuildContext context, AppUser user) => Navigator.of(context).push(
        MaterialPageRoute(fullscreenDialog: true, builder: (_) => MyEntryQrDialog(user: user)),
      );

  @override
  State<MyEntryQrDialog> createState() => _MyEntryQrDialogState();
}

class _MyEntryQrDialogState extends State<MyEntryQrDialog> {
  String? _key; // telefonda shifrlangan holda saqlanadi: internetsiz ham kod chiqadi
  String? _code;
  String? _error;
  bool _offline = false;
  int _left = EntryQr.step;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _key = EntryQr.cachedKey(widget.user.id);
    _regenerate();
    _refreshKey();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _regenerate());
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// Internet bo'lsa kalit yangilanadi (admin kartani yangilagan bo'lishi mumkin)
  Future<void> _refreshKey() async {
    try {
      final k = await context.read<AppRepositories>().attendance.myQrKey(userId: widget.user.id);
      if (k.isEmpty || !mounted) return;
      _key = k;
      _offline = false;
      _regenerate();
      // Keyingi safar internetsiz ochish uchun (saqlanmasa ham hozirgi kod ishlayveradi)
      try {
        await EntryQr.saveKey(widget.user.id, k);
      } catch (_) {}
    } catch (_) {
      if (!mounted) return;
      setState(() => _offline = true);
      _regenerate();
    }
  }

  void _regenerate() {
    if (!mounted) return;
    final now = DateTime.now();
    final key = _key;
    setState(() {
      _left = EntryQr.secondsLeft(now);
      if (key == null || key.isEmpty) {
        _code = null;
        _error = _offline
            ? 'Kod birinchi marta internet bilan ochilishi kerak. Keyin internetsiz ham ishlaydi.'
            : null;
      } else {
        _code = EntryQr.code(userId: widget.user.id, key: key, at: now);
        _error = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // QR yorug' fonda yaxshi o'qiladi: tungi rejimda ham oq
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 0,
        title: const Text('Kirish QR kodim', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(widget.user.fullName,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w900, color: Colors.black)),
                const SizedBox(height: 16),
                if (_code != null)
                  QrImageView(
                    key: const ValueKey('my_entry_qr'),
                    data: _code!,
                    size: 260,
                    backgroundColor: Colors.white,
                  )
                else if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(children: [
                      const Icon(Icons.wifi_off_rounded, size: 48, color: Color(0xFFEF4444)),
                      const SizedBox(height: 8),
                      Text(_error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.black87)),
                      const SizedBox(height: 8),
                      FilledButton(onPressed: _refreshKey, child: const Text('Qayta urinish')),
                    ]),
                  )
                else
                  const Padding(padding: EdgeInsets.all(60), child: CircularProgressIndicator()),
                const SizedBox(height: 14),
                if (_code != null)
                  Text('$_left soniyadan keyin yangilanadi',
                      style: TextStyle(color: AppColors.muted, fontSize: 13)),
                if (_code != null && _offline)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('Internet yo‘q — kod telefonning o‘zida hosil qilindi',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFFF59E0B), fontSize: 12.5)),
                  ),
                const SizedBox(height: 18),
                const Text(
                  'Telefonni eshikdagi skanerga tuting.\n'
                  'Birinchi skan — kirdi, ikkinchisi — chiqdi.\n'
                  'Kod bir martalik: rasmga olib boshqaga yuborilsa ishlamaydi.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.black87, height: 1.4),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
