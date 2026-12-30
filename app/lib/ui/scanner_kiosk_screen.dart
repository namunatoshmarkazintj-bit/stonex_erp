import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../data/api_client.dart' show ApiException;
import '../data/repositories.dart';
import '../data/scan_queue_store.dart';
import '../domain/models.dart';
import 'qr_scanner_screen.dart';

/// Eshik oldidagi kompyuter: USB QR skaner klaviatura kabi kodni yozib, Enter bosadi.
/// Toq skan — kirdi, juft — chiqdi; 15 daqiqa ichidagi teskari skan hisobga olinmaydi (server hal qiladi).
class ScannerKioskScreen extends StatefulWidget {
  const ScannerKioskScreen({super.key});

  @override
  State<ScannerKioskScreen> createState() => _ScannerKioskScreenState();
}

enum _Tone { idle, inOk, outOk, neutral, error }

class _ScannerKioskScreenState extends State<ScannerKioskScreen> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  Timer? _resetTimer;
  Timer? _refreshTimer;
  bool _busy = false;
  _Tone _tone = _Tone.idle;
  String _title = 'QR kartani skanerga tuting';
  String _subtitle = 'Birinchi skan — kirdi, ikkinchisi — chiqdi';
  List<ScanRow> _rows = const [];
  int _pending = 0; // internet kutayotgan skanlar
  bool _flushing = false;
  Timer? _flushTimer;

  @override
  void initState() {
    super.initState();
    _pending = ScanQueueStore.load().length;
    _loadRows();
    _flush();
    _refreshTimer = Timer.periodic(const Duration(seconds: 60), (_) => _loadRows());
    _flushTimer = Timer.periodic(const Duration(seconds: 20), (_) => _flush());
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    _refreshTimer?.cancel();
    _flushTimer?.cancel();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadRows() async {
    try {
      final rows = await context.read<AppRepositories>().attendance.scans();
      if (mounted) setState(() => _rows = rows);
    } catch (_) {}
  }

  String _hm(DateTime? d) => d == null
      ? ''
      : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  /// Internet yo'qligi yoki server vaqtincha ishlamasligi: skan navbatda qoladi
  static bool _retryable(ApiException e) =>
      e.status == null || e.status! >= 500 || const {401, 403, 408, 429}.contains(e.status);

  /// Navbatdagi skanlarni asl vaqti bilan, tartib bo'yicha yuboradi. Internet yo'q bo'lsa to'xtaydi.
  Future<void> _flush() async {
    if (_flushing) return;
    _flushing = true;
    final repo = context.read<AppRepositories>().attendance;
    var sent = 0;
    try {
      var queue = ScanQueueStore.load();
      while (queue.isNotEmpty) {
        final item = queue.first;
        try {
          await repo.scan(item.code, device: 'Eshik (oflayn)', scannedAt: item.scannedAt);
          sent++;
        } on ApiException catch (e) {
          if (_retryable(e)) break;
          // Server rad etdi (karta noto'g'ri va h.k.): qayta yuborishdan foyda yo'q
        } catch (_) {
          break;
        }
        queue = ScanQueueStore.load().where((x) => x.id != item.id).toList();
        await ScanQueueStore.save(queue);
      }
      if (mounted) setState(() => _pending = queue.length);
      if (sent > 0) _loadRows();
    } finally {
      _flushing = false;
    }
  }

  Future<void> _queue(String code, DateTime at) async {
    await ScanQueueStore.add(PendingScan(
        id: '${at.microsecondsSinceEpoch}-${code.hashCode}', code: code, scannedAt: at));
    if (mounted) setState(() => _pending = ScanQueueStore.load().length);
    _show(_Tone.neutral, 'Skan saqlandi (internet yo‘q)',
        '${_hm(at)} · Internet kelishi bilan bazaga yoziladi');
  }

  /// Telefonda ekran klaviaturasi o'zi ochilib qolmasin (USB skaner baribir yozadi)
  bool get _isMobile =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  /// Zaxira yo'l: elektr yo'q yoki USB skaner buzilganda — telefon/planshet kamerasi bilan
  Future<void> _scanWithCamera() async {
    final code = await QrScannerScreen.scanCode(context, title: 'Xodim QR kodini skanerlang');
    if (!mounted) return;
    if (code != null && code.trim().isNotEmpty) {
      await _submit(code);
    } else {
      _focus.requestFocus();
    }
  }

  Future<void> _submit(String raw) async {
    final code = raw.trim();
    _ctrl.clear();
    _focus.requestFocus();
    if (code.isEmpty || _busy) return;
    final at = DateTime.now();
    // Navbatda yuborilmagan skan bo'lsa — tartib buzilmasin: bu ham navbat oxiriga
    if (ScanQueueStore.load().isNotEmpty) {
      await _queue(code, at);
      _flush();
      return;
    }
    setState(() => _busy = true);
    try {
      final r = await context.read<AppRepositories>().attendance.scan(code, device: 'Eshik');
      final tone = switch (r.result) {
        'cancelled_pair' || 'repeat' => _Tone.neutral,
        _ => r.kind == 'in' ? _Tone.inOk : _Tone.outOk,
      };
      _show(tone, '${r.fullName} — ${r.kind == 'in' ? 'KIRDI' : 'CHIQDI'}',
          '${_hm(r.scannedAt)} · ${r.message}');
      _loadRows();
    } on ApiException catch (e) {
      if (_retryable(e)) {
        await _queue(code, at);
      } else {
        // 409/410 — telefondagi bir martalik kod ishlatilgan yoki eskirgan
        final phone = e.status == 409 || e.status == 410;
        _show(_Tone.error, phone ? 'Telefondagi kod yangilansin' : 'Karta tanilmadi', e.message);
      }
    } catch (_) {
      await _queue(code, at);
    } finally {
      if (mounted) setState(() => _busy = false);
      _focus.requestFocus();
    }
  }

  void _show(_Tone tone, String title, String subtitle) {
    if (!mounted) return;
    setState(() {
      _tone = tone;
      _title = title;
      _subtitle = subtitle;
    });
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 6), () {
      if (!mounted) return;
      setState(() {
        _tone = _Tone.idle;
        _title = 'QR kartani skanerga tuting';
        _subtitle = 'Birinchi skan — kirdi, ikkinchisi — chiqdi';
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final (color, icon) = switch (_tone) {
      _Tone.inOk => (const Color(0xFF10B981), Icons.login_rounded),
      _Tone.outOk => (const Color(0xFFF59E0B), Icons.logout_rounded),
      _Tone.neutral => (const Color(0xFF64748B), Icons.undo_rounded),
      _Tone.error => (const Color(0xFFEF4444), Icons.error_outline_rounded),
      _Tone.idle => (const Color(0xFF3B82F6), Icons.qr_code_scanner_rounded),
    };
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => _focus.requestFocus(),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Skaner — kirish va chiqish',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: context.inkColor)),
            const SizedBox(height: 4),
            Text('15 daqiqa ichida kirib-chiqish yoki chiqib-qaytish hisobga olinmaydi',
                style: TextStyle(fontSize: 13, color: context.mutedColor)),
            const SizedBox(height: 14),
            AnimatedContainer(
              key: const ValueKey('scan_panel'),
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 26),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: color.withValues(alpha: 0.5), width: 2),
              ),
              child: Column(
                children: [
                  Icon(icon, size: 64, color: color),
                  const SizedBox(height: 10),
                  Text(_title,
                      key: const ValueKey('scan_title'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: color)),
                  const SizedBox(height: 6),
                  Text(_subtitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 15, color: context.inkColor)),
                  const SizedBox(height: 14),
                  // Skaner shu maydonga yozadi (Enter bilan yuboriladi); qo'lda ham kiritish mumkin
                  SizedBox(
                    width: 320,
                    child: TextField(
                      key: const ValueKey('scan_input'),
                      controller: _ctrl,
                      focusNode: _focus,
                      autofocus: true,
                      obscureText: true, // karta kodi ekranda ko'rinmaydi
                      enabled: !_busy,
                      keyboardType: _isMobile ? TextInputType.none : null,
                      textAlign: TextAlign.center,
                      onSubmitted: _submit,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: _busy ? 'Tekshirilmoqda...' : 'Skaner kutilmoqda',
                        prefixIcon: const Icon(Icons.qr_code_2_rounded),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  if (!kIsWeb) ...[
                    const SizedBox(height: 12),
                    // Elektr yo'q yoki skaner buzilganda: telefon kamerasi bilan (chiroq ham yoqiladi)
                    SizedBox(
                      width: 320,
                      child: FilledButton.icon(
                        key: const ValueKey('scan_camera'),
                        onPressed: _busy ? null : _scanWithCamera,
                        icon: const Icon(Icons.photo_camera_rounded),
                        label: const Text('Kamera bilan skanerlash'),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(children: [
              Icon(Icons.history_rounded, size: 18, color: context.mutedColor),
              const SizedBox(width: 6),
              Text('Bugungi skanlar',
                  style: TextStyle(fontWeight: FontWeight.w800, color: context.inkColor)),
              const Spacer(),
              if (_pending > 0)
                Container(
                  key: const ValueKey('scan_pending'),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text('$_pending ta skan internet kutmoqda',
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFFB45309))),
                ),
              IconButton(
                  tooltip: 'Yangilash',
                  onPressed: _loadRows,
                  icon: const Icon(Icons.refresh_rounded)),
            ]),
            Expanded(
              child: _rows.isEmpty
                  ? Center(
                      child: Text('Bugun hali skan yo‘q',
                          style: TextStyle(color: context.mutedColor)))
                  : ListView.separated(
                      itemCount: _rows.length,
                      separatorBuilder: (_, __) => Divider(height: 1, color: context.borderColor),
                      itemBuilder: (_, i) => _row(context, _rows[i]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, ScanRow r) {
    final isIn = r.kind == 'in';
    final color = r.cancelled
        ? const Color(0xFF94A3B8)
        : (isIn ? const Color(0xFF10B981) : const Color(0xFFF59E0B));
    final status = r.cancelled
        ? 'Hisoblanmadi'
        : (r.pending ? '15 daqiqa kutilmoqda' : 'Tasdiqlangan');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SizedBox(
              width: 52,
              child: Text(_hm(r.scannedAt),
                  style: TextStyle(fontWeight: FontWeight.w800, color: context.inkColor))),
          Icon(isIn ? Icons.login_rounded : Icons.logout_rounded, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(r.fullName,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: context.inkColor,
                    decoration: r.cancelled ? TextDecoration.lineThrough : null)),
          ),
          Text(isIn ? 'Kirdi' : 'Chiqdi',
              style: TextStyle(fontWeight: FontWeight.w800, color: color)),
          const SizedBox(width: 10),
          SizedBox(
            width: 140,
            child: Text(status,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: context.mutedColor)),
          ),
        ],
      ),
    );
  }
}
