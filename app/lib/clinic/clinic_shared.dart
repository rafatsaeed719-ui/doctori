import 'package:flutter/material.dart';

import '../core/l10n.dart';
import '../core/look3d.dart';
import '../core/supa.dart';

String isoDate(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime todayOnly() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

/// Parses numbers that may come back as num or as text (numeric columns).
num asNum(Object? v) => v is num ? v : (num.tryParse('${v ?? 0}') ?? 0);

String money(Object? v) {
  final n = asNum(v);
  return n == n.roundToDouble() ? '${n.toInt()}' : n.toStringAsFixed(2);
}

/// Patients linked to the acting doctor (name, phone, avatar). Works for the doctor and for assistants.
Future<Map<String, Map<String, dynamic>>> linkedPatients() async {
  final rows = await rpcList('clinic_patients', {'p_doctor': actingDoctorId()});
  return {for (final r in rows) r['patient_id'] as String: r};
}

/// Today's visits (the queue) for the acting doctor, ordered by queue number.
Future<List<Map<String, dynamic>>> todaysVisits() async {
  final rows = await supa
      .from('visits')
      .select()
      .eq('doctor_id', actingDoctorId())
      .eq('visit_date', isoDate(todayOnly()))
      .order('queue_no');
  return List<Map<String, dynamic>>.from(rows);
}

(String, Color) visitStatusInfo(String? s) => switch (s) {
      'called' => (tr('دخّل المريض', 'Called in'), Tone.green),
      'done' => (tr('خلص', 'Done'), Colors.grey),
      'cancelled' => (tr('ملغي', 'Cancelled'), Tone.red),
      _ => (tr('مستني', 'Waiting'), Tone.orange),
    };

(String, Color) visitKindInfo(String? k) => k == 'revisit'
    ? (tr('إعادة', 'Re-visit'), Tone.teal)
    : (tr('كشف', 'Visit'), Tone.blue);

(String, Color) followupStatusInfo(String? s) => switch (s) {
      'done' => (tr('اتعمل', 'Done'), Tone.green),
      'missed' => (tr('ما جاش', 'Missed'), Tone.red),
      'cancelled' => (tr('ملغي', 'Cancelled'), Colors.grey),
      _ => (tr('محجوز', 'Scheduled'), Tone.blue),
    };

const _monthsAr = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
const _monthsEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String monthName(int m) => tr(_monthsAr[m - 1], _monthsEn[m - 1]);

String fmtDateTime(DateTime d) {
  final l = d.toLocal();
  final hh = l.hour.toString().padLeft(2, '0');
  final mm = l.minute.toString().padLeft(2, '0');
  return '${l.day} ${monthName(l.month)} ${l.year} · $hh:$mm';
}

String fmtDay(DateTime d) => '${d.day} ${monthName(d.month)} ${d.year}';

class ClinicSection extends StatelessWidget {
  const ClinicSection(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Row(children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
        ),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

class CountBox extends StatelessWidget {
  const CountBox({super.key, required this.label, required this.value, required this.color});
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Column(children: [
          Text(value, style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w900, color: color)),
          const SizedBox(height: 2),
          Text(label, style: tt.bodySmall, textAlign: TextAlign.center),
        ]),
      ),
    );
  }
}
