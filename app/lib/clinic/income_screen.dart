import 'package:flutter/material.dart';

import '../core/l10n.dart';
import '../core/look3d.dart';
import '../core/supa.dart';
import '../core/widgets.dart';
import 'clinic_shared.dart';

/// Monthly income for the last 12 months.
/// Doctor: visits (كشوفات) and re-visits (إعادات) in two colours, only for visits marked ✓ or done.
/// Admin (platform): subscription payments.
class IncomeScreen extends StatefulWidget {
  const IncomeScreen({super.key, this.admin = false});
  final bool admin;

  @override
  State<IncomeScreen> createState() => _IncomeScreenState();
}

class _IncomeScreenState extends State<IncomeScreen> {
  List<Map<String, dynamic>> _rows = [];
  Object? _error;
  bool _loading = true;

  static const _visitColor = Tone.blue;
  static const _revisitColor = Tone.teal;
  static const _platformColor = Tone.indigo;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = widget.admin
          ? await rpcList('admin_monthly_income', {'p_months': 12})
          : await rpcList('doctor_monthly_income', {'p_doctor': myId, 'p_months': 12});
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  /// The last 12 months, oldest first, with a row (or zeros) for each month.
  List<(DateTime, Map<String, dynamic>?)> _months() {
    final now = DateTime.now();
    final out = <(DateTime, Map<String, dynamic>?)>[];
    for (var i = 11; i >= 0; i--) {
      final m = DateTime(now.year, now.month - i);
      Map<String, dynamic>? row;
      for (final r in _rows) {
        final d = DateTime.tryParse('${r['month']}');
        if (d != null && d.year == m.year && d.month == m.month) row = r;
      }
      out.add((m, row));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(widget.admin ? tr('دخل المنصة', 'Platform income') : tr('الدخل الشهري', 'Monthly income'))),
      body: _loading
          ? const LoadingView()
          : _error != null
              ? ErrorView(message: friendlyError(_error!), onRetry: _load, details: errorDetails(_error!))
              : RefreshList(
                  onRefresh: _load,
                  children: widget.admin ? _adminBody(tt) : _doctorBody(tt),
                ),
    );
  }

  List<Widget> _doctorBody(TextTheme tt) {
    final months = _months();
    final now = months.last.$2;
    final prev = months.length > 1 ? months[months.length - 2].$2 : null;
    final thisTotal = asNum(now?['total']);
    final prevTotal = asNum(prev?['total']);
    final patients = asNum(now?['visits_count']) + asNum(now?['revisits_count']);
    final change = prevTotal == 0 ? null : ((thisTotal - prevTotal) / prevTotal * 100);
    return [
      Row(children: [
        CountBox(label: tr('دخل الشهر ده', 'This month'), value: money(thisTotal), color: Tone.green),
        const SizedBox(width: 8),
        CountBox(
          label: tr('مقارنة بالشهر اللي فات', 'vs last month'),
          value: change == null ? '–' : '${change >= 0 ? '+' : ''}${change.toStringAsFixed(0)}%',
          color: change == null || change >= 0 ? Tone.blue : Tone.red,
        ),
        const SizedBox(width: 8),
        CountBox(label: tr('عدد المرضى', 'Patients'), value: '$patients', color: Tone.orange),
      ]),
      const SizedBox(height: 12),
      _ChartCard(
        title: tr('آخر 12 شهر', 'Last 12 months'),
        legend: [(tr('كشوفات', 'Visits'), _visitColor), (tr('إعادات', 'Re-visits'), _revisitColor)],
        months: months,
        segments: (r) => [(asNum(r?['visits_income']).toDouble(), _visitColor), (asNum(r?['revisits_income']).toDouble(), _revisitColor)],
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            tr('الدخل بيتحسب من الكشوفات والإعادات اللي اتعلّمت ✓ أو خلصت، بأسعار قايمة الأسعار.',
                'Income counts visits marked ✓ or done, at your price list.'),
            style: tt.bodySmall,
          ),
        ),
      ),
    ];
  }

  List<Widget> _adminBody(TextTheme tt) {
    final months = _months();
    final now = months.last.$2;
    return [
      Row(children: [
        CountBox(label: tr('دخل الشهر ده', 'This month'), value: money(now?['total']), color: _platformColor),
        const SizedBox(width: 8),
        CountBox(label: tr('عدد المدفوعات', 'Payments'), value: '${asNum(now?['payments_count'])}', color: Tone.orange),
      ]),
      const SizedBox(height: 12),
      _ChartCard(
        title: tr('آخر 12 شهر', 'Last 12 months'),
        legend: [(tr('اشتراكات', 'Subscriptions'), _platformColor)],
        months: months,
        segments: (r) => [(asNum(r?['total']).toDouble(), _platformColor)],
      ),
    ];
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.title, required this.legend, required this.months, required this.segments});
  final String title;
  final List<(String, Color)> legend;
  final List<(DateTime, Map<String, dynamic>?)> months;
  final List<(double, Color)> Function(Map<String, dynamic>? row) segments;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final bars = [for (final m in months) segments(m.$2)];
    final labels = [for (final m in months) monthName(m.$1.month).substring(0, 3)];
    return GlassCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        Wrap(spacing: 12, children: [
          for (final (label, color) in legend)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 12, height: 12, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
              const SizedBox(width: 6),
              Text(label, style: tt.bodySmall),
            ]),
        ]),
        const SizedBox(height: 12),
        SizedBox(
          height: 220,
          width: double.infinity,
          child: CustomPaint(
            painter: _BarsPainter(
              bars: bars,
              labels: labels,
              textColor: tt.bodySmall?.color ?? Colors.grey,
              rtl: L10n.isAr,
            ),
          ),
        ),
      ]),
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({required this.bars, required this.labels, required this.textColor, required this.rtl});

  /// Each month is a stack of (value, colour) segments, bottom first.
  final List<List<(double, Color)>> bars;
  final List<String> labels;
  final Color textColor;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    const labelHeight = 22.0;
    final chartHeight = size.height - labelHeight;

    var maxTotal = 0.0;
    for (final b in bars) {
      final total = b.fold<double>(0, (s, seg) => s + seg.$1);
      if (total > maxTotal) maxTotal = total;
    }

    final baseline = Paint()
      ..color = textColor.withValues(alpha: 0.2)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, chartHeight), Offset(size.width, chartHeight), baseline);

    final n = bars.length;
    if (n == 0) return;
    final slot = size.width / n;
    final barWidth = slot * 0.55;

    for (var i = 0; i < n; i++) {
      final x = i * slot + (slot - barWidth) / 2;
      var yBottom = chartHeight;
      for (final (value, color) in bars[i]) {
        if (maxTotal == 0 || value <= 0) continue;
        final h = value / maxTotal * (chartHeight - 8);
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(x, yBottom - h, barWidth, h),
          const Radius.circular(4),
        );
        canvas.drawRRect(rect, Paint()..color = color);
        yBottom -= h;
      }
      final tp = TextPainter(
        text: TextSpan(text: labels[i], style: TextStyle(fontSize: 10, color: textColor)),
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      )..layout(maxWidth: slot);
      tp.paint(canvas, Offset(i * slot + (slot - tp.width) / 2, chartHeight + 4));
    }
  }

  @override
  bool shouldRepaint(covariant _BarsPainter old) =>
      old.bars != bars || old.labels != labels || old.textColor != textColor || old.rtl != rtl;
}
