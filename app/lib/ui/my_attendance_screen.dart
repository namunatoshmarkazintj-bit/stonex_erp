import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/repositories.dart';
import '../domain/models.dart';
import 'my_entry_qr_dialog.dart';

/// Xodim kabineti → «Davomat»: o'zining shu oydagi ishga kelgan kunlari, ishlab topgan puli,
/// ish orasida olgan pullari (avans/oylik) va oy oxirida qo'liga tegadigan puli.
/// Server faqat kirgan xodimning o'z ma'lumotini qaytaradi.
class MyAttendanceScreen extends StatefulWidget {
  final AppUser user;
  const MyAttendanceScreen({super.key, required this.user});

  @override
  State<MyAttendanceScreen> createState() => _MyAttendanceScreenState();
}

const _uzMonths = [
  'Yanvar', 'Fevral', 'Mart', 'Aprel', 'May', 'Iyun',
  'Iyul', 'Avgust', 'Sentabr', 'Oktabr', 'Noyabr', 'Dekabr',
];

/// Xodim olgan pul (avans/oylik): qizil va minus bilan ko'rsatiladi
const _paidRed = Color(0xFFEF4444);

class _MyAttendanceScreenState extends State<MyAttendanceScreen> {
  late DateTime _month;
  MySalary? _data;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    _load();
  }

  String get _monthKey => '${_month.year}-${_month.month.toString().padLeft(2, '0')}';

  bool get _isCurrentMonth {
    final now = DateTime.now();
    return _month.year == now.year && _month.month == now.month;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await context
          .read<AppRepositories>()
          .attendance
          .mySalary(month: _monthKey, userId: widget.user.id);
      if (!mounted) return;
      setState(() {
        _data = d;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Ma’lumotni yuklab bo‘lmadi. Internetni tekshirib, qayta urinib ko‘ring.';
        _loading = false;
      });
    }
  }

  void _shift(int delta) {
    final next = DateTime(_month.year, _month.month + delta);
    final now = DateTime.now();
    if (next.isAfter(DateTime(now.year, now.month))) return;
    setState(() => _month = next);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          _header(context),
          const SizedBox(height: 12),
          // Eshikdagi skanerga telefonni tutish uchun (qog'oz karta shart emas)
          FilledButton.icon(
            key: const ValueKey('open_entry_qr'),
            onPressed: () => MyEntryQrDialog.show(context, widget.user),
            icon: const Icon(Icons.qr_code_2_rounded),
            label: const Text('Kirish QR kodim'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 14),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            _errorBox(context)
          else if (_data != null)
            ..._body(context, _data!),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Davomat',
                  style: TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w900, color: context.inkColor)),
              const SizedBox(height: 2),
              Text(widget.user.fullName,
                  style: TextStyle(fontSize: 13, color: context.mutedColor)),
            ],
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: context.cardColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: context.borderColor),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: const ValueKey('my_att_prev'),
                tooltip: 'Oldingi oy',
                onPressed: () => _shift(-1),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Text('${_uzMonths[_month.month - 1]} ${_month.year}',
                  style: TextStyle(fontWeight: FontWeight.w800, color: context.inkColor)),
              IconButton(
                key: const ValueKey('my_att_next'),
                tooltip: 'Keyingi oy',
                onPressed: _isCurrentMonth ? null : () => _shift(1),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _errorBox(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFEF4444).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.wifi_off_rounded, color: Color(0xFFEF4444)),
          const SizedBox(width: 10),
          Expanded(child: Text(_error!, style: TextStyle(color: context.inkColor))),
          TextButton(onPressed: _load, child: const Text('Qayta')),
        ],
      ),
    );
  }

  List<Widget> _body(BuildContext context, MySalary d) {
    final r = d.report;
    final earned = r.netSalary; // ishlagan haqi + mukofot − jarima
    final cards = [
      _Kpi(
        key: const ValueKey('kpi_days'),
        icon: Icons.event_available_rounded,
        color: const Color(0xFF3B82F6),
        title: 'Ishga kelgan kunlar',
        value: '${r.daysWorked} kun',
        sub: r.monthDays > 0
            ? '${r.monthDays} kundan${r.daysLate > 0 ? ' · ${r.daysLate} marta kechikkan' : ''}'
            : null,
      ),
      _Kpi(
        key: const ValueKey('kpi_earned'),
        icon: Icons.work_history_rounded,
        color: const Color(0xFF10B981),
        title: 'Ishlab topgan puli',
        value: money(earned),
        sub: 'Oylik stavka: ${money(r.baseSalary)}',
      ),
      _Kpi(
        key: const ValueKey('kpi_paid'),
        icon: Icons.payments_rounded,
        color: _paidRed,
        title: 'Ish orasida olgan puli',
        value: r.paidAmount > 0 ? '− ${money(r.paidAmount)}' : money(0),
        valueColor: r.paidAmount > 0 ? _paidRed : null,
        sub: d.payments.isEmpty ? 'Hali pul olinmagan' : '${d.payments.length} marta olingan',
      ),
      _Kpi(
        key: const ValueKey('kpi_remaining'),
        icon: Icons.account_balance_wallet_rounded,
        color: const Color(0xFF8B5CF6),
        title: _isCurrentMonth ? 'Oy oxirida oladigan puli' : 'Qolgan puli',
        value: money(r.remainingSalary),
        sub: _isCurrentMonth ? 'Bugungacha hisoblangan' : (r.isPaid ? 'To‘liq to‘langan' : null),
        highlight: true,
      ),
    ];

    return [
      LayoutBuilder(builder: (ctx, c) {
        final cols = c.maxWidth >= 900 ? 4 : 2;
        const gap = 10.0;
        final w = (c.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final k in cards) SizedBox(width: w, child: k)],
        );
      }),
      const SizedBox(height: 16),
      _section(
        context,
        'Hisob-kitob',
        Icons.calculate_rounded,
        Column(
          children: [
            _line(context, 'Ishlagan kunlari uchun', money(r.calculatedSalary)),
            if (r.bonus > 0) _line(context, 'Mukofot / qo‘shimcha ish', '+ ${money(r.bonus)}',
                color: const Color(0xFF10B981)),
            if (r.deduction > 0) _line(context, 'Kechikish uchun ushlab qolingan', '− ${money(r.deduction)}',
                color: const Color(0xFFEF4444)),
            const Divider(height: 18),
            _line(context, 'Jami ishlab topgani', money(earned), bold: true),
            _line(context, 'Ish orasida olgani', '− ${money(r.paidAmount)}',
                color: _paidRed),
            const Divider(height: 18),
            _line(context, _isCurrentMonth ? 'Oy oxirida oladigani' : 'Qolgan puli',
                money(r.remainingSalary), bold: true, color: const Color(0xFF8B5CF6)),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _section(
        context,
        'Olgan pullari',
        Icons.receipt_long_rounded,
        d.payments.isEmpty && d.bonuses.isEmpty
            ? _empty(context, 'Bu oyda hali pul olinmagan')
            : Column(children: [
                for (final p in d.payments) _move(context, p, 'Avans / oylik', _paidRed, minus: true),
                for (final b in d.bonuses) _move(context, b, 'Mukofot', const Color(0xFF10B981)),
              ]),
      ),
      const SizedBox(height: 12),
      _section(
        context,
        'Ishga kelgan kunlar',
        Icons.calendar_month_rounded,
        d.days.isEmpty
            ? _empty(context, 'Bu oyda davomat yozilmagan')
            : Column(children: [for (final a in d.days.reversed) _day(context, a)]),
      ),
    ];
  }

  Widget _section(BuildContext context, String title, IconData icon, Widget child) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Icon(icon, size: 18, color: context.mutedColor),
            const SizedBox(width: 8),
            Text(title,
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: context.inkColor)),
          ]),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  Widget _line(BuildContext context, String label, String value,
      {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(label,
                style: TextStyle(
                    color: bold ? context.inkColor : context.mutedColor,
                    fontWeight: bold ? FontWeight.w800 : FontWeight.w500)),
          ),
          Text(value,
              style: TextStyle(
                  fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
                  color: color ?? context.inkColor)),
        ],
      ),
    );
  }

  Widget _empty(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(text, style: TextStyle(color: context.mutedColor)),
      );

  String _date(DateTime? d) => d == null
      ? ''
      : '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  String _time(DateTime? d) =>
      d == null ? '—' : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  Widget _move(BuildContext context, SalaryMoveItem m, String kind, Color color, {bool minus = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
            child: Icon(Icons.south_west_rounded, size: 16, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(kind, style: TextStyle(fontWeight: FontWeight.w700, color: context.inkColor)),
                if (m.date != null)
                  Text(_date(m.date), style: TextStyle(fontSize: 12, color: context.mutedColor)),
              ],
            ),
          ),
          Text(minus ? '− ${money(m.amount)}' : '+ ${money(m.amount)}',
              style: TextStyle(fontWeight: FontWeight.w800, color: color)),
        ],
      ),
    );
  }

  Widget _day(BuildContext context, AttendanceRecord a) {
    final (label, color) = switch (a.status) {
      'late' => ('Kechikdi', const Color(0xFFF59E0B)),
      'absent' => ('Kelmadi', const Color(0xFFEF4444)),
      'half_day' => ('Yarim kun', const Color(0xFF3B82F6)),
      _ => ('Keldi', const Color(0xFF10B981)),
    };
    final parts = a.date.split('-');
    final dateText = parts.length == 3 ? '${parts[2]}.${parts[1]}' : a.date;
    final h = a.workedHours.floor();
    final mins = ((a.workedHours - h) * 60).round();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 52,
            child: Text(dateText,
                style: TextStyle(fontWeight: FontWeight.w800, color: context.inkColor)),
          ),
          Expanded(
            child: Text('${_time(a.checkIn)} – ${_time(a.checkOut)}'
                '${a.workedHours > 0 ? ' · $h soat${mins > 0 ? ' $mins daq' : ''}' : ''}',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: context.mutedColor, fontSize: 13)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
            child: Text(label,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: color)),
          ),
        ],
      ),
    );
  }
}

class _Kpi extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String value;
  final String? sub;
  final bool highlight;
  final Color? valueColor;

  const _Kpi({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.value,
    this.sub,
    this.highlight = false,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: highlight ? color.withValues(alpha: 0.10) : context.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: highlight ? color.withValues(alpha: 0.45) : context.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: 18, color: color),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700, color: context.mutedColor)),
            ),
          ]),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value,
                style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    color: valueColor ?? (highlight ? color : context.inkColor))),
          ),
          if (sub != null) ...[
            const SizedBox(height: 4),
            Text(sub!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: context.mutedColor)),
          ],
        ],
      ),
    );
  }
}
