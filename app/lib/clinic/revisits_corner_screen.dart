import 'package:flutter/material.dart';

import '../core/avatar.dart';
import '../core/l10n.dart';
import '../core/live_sync.dart';
import '../core/look3d.dart';
import '../core/supa.dart';
import '../core/widgets.dart';
import '../doctor/patient_file_screen.dart';
import 'clinic_shared.dart';

/// The revisits corner: a week calendar, then today's revisits, the coming ones, and the missed ones.
/// A revisit is booked automatically from a prescription's next visit, or added by hand here.
class RevisitsCornerScreen extends StatefulWidget {
  const RevisitsCornerScreen({super.key});

  @override
  State<RevisitsCornerScreen> createState() => _RevisitsCornerScreenState();
}

class _RevisitsCornerScreenState extends State<RevisitsCornerScreen> with LiveReload<RevisitsCornerScreen> {
  @override
  void onLiveChange() => _load();

  List<Map<String, dynamic>> _rows = [];
  Map<String, Map<String, dynamic>> _patients = {};
  DateTime _weekStart = todayOnly();
  DateTime? _selected;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final from = todayOnly().subtract(const Duration(days: 30));
      final to = todayOnly().add(const Duration(days: 60));
      final rows = await supa
          .from('followups')
          .select('id, patient_id, scheduled_at, title, notes, status, prescription_id')
          .eq('doctor_id', actingDoctorId())
          .gte('scheduled_at', from.toUtc().toIso8601String())
          .lt('scheduled_at', to.toUtc().toIso8601String())
          .order('scheduled_at');
      final patients = await linkedPatients();
      if (!mounted) return;
      setState(() {
        _rows = List<Map<String, dynamic>>.from(rows);
        _patients = patients;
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

  DateTime _when(Map<String, dynamic> r) => DateTime.parse('${r['scheduled_at']}').toLocal();

  DateTime _day(Map<String, dynamic> r) {
    final w = _when(r);
    return DateTime(w.year, w.month, w.day);
  }

  Future<void> _setStatus(Map<String, dynamic> r, String status) async {
    try {
      await rpc('set_followup_status', {'p_id': r['id'], 'p_status': status});
      _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _addRevisit() async {
    final patients = [for (final p in _patients.values) p]
      ..sort((a, b) => '${a['patient_name']}'.compareTo('${b['patient_name']}'));
    final patient = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.65),
          child: patients.isEmpty
              ? Padding(padding: const EdgeInsets.all(24), child: Text(tr('مفيش مرضى لسه', 'No patients yet')))
              : ListView(shrinkWrap: true, children: [
                  for (final p in patients)
                    ListTile(
                      leading: UserAvatar(url: p['avatar_url'] as String?, name: p['patient_name'] as String?, radius: 18),
                      title: Text('${p['patient_name']}'),
                      onTap: () => Navigator.pop(c, p),
                    ),
                ]),
        ),
      ),
    );
    if (patient == null || !mounted) return;
    final date = await showDatePicker(
      context: context,
      initialDate: todayOnly().add(const Duration(days: 7)),
      firstDate: todayOnly(),
      lastDate: todayOnly().add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final at = DateTime(date.year, date.month, date.day, 9).toUtc().toIso8601String();
    await runBusy(context, () async {
      await rpc('schedule_followup', {
        'p_patient': patient['patient_id'],
        'p_at': at,
        'p_title': tr('إعادة', 'Re-visit'),
        'p_notes': null,
        'p_plan': null,
        'p_doctor': actingDoctorId(),
      });
    }, success: tr('الإعادة اتحجزت ✓', 'Re-visit booked ✓'));
    _load();
  }

  void _openPatient(Map<String, dynamic> r) {
    final p = _patients[r['patient_id']];
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PatientFileScreen(patient: {
          'patient_id': r['patient_id'],
          'patient_name': p?['patient_name'] ?? '',
          'phone': p?['phone'],
          'link_id': null,
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final today = todayOnly();
    final scheduled = _rows.where((r) => r['status'] == 'scheduled').toList();
    final todayList = scheduled.where((r) => _day(r) == today).toList();
    final upcoming = scheduled.where((r) => _day(r).isAfter(today)).toList();
    final missed = _rows.where((r) {
      if (r['status'] == 'missed') return true;
      return r['status'] == 'scheduled' && _day(r).isBefore(today);
    }).toList()
      ..sort((a, b) => _when(b).compareTo(_when(a)));
    final selected = _selected;
    final selectedList = selected == null ? const <Map<String, dynamic>>[] : _rows.where((r) => _day(r) == selected).toList();

    return Scaffold(
      appBar: AppBar(title: Text(tr('ركن الإعادة', 'Re-visits corner'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addRevisit,
        icon: const Icon(Icons.add_rounded),
        label: Text(tr('إعادة جديدة', 'New re-visit')),
      ),
      body: _loading
          ? const LoadingView()
          : _error != null
              ? ErrorView(message: friendlyError(_error!), onRetry: _load, details: errorDetails(_error!))
              : RefreshList(
                  onRefresh: _load,
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 100),
                  children: [
                    Row(children: [
                      IconButton(
                        tooltip: tr('الأسبوع اللي قبله', 'Previous week'),
                        onPressed: () => setState(() => _weekStart = _weekStart.subtract(const Duration(days: 7))),
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                      Expanded(
                        child: Text(
                          '${fmtDay(_weekStart)} – ${fmtDay(_weekStart.add(const Duration(days: 6)))}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      IconButton(
                        tooltip: tr('الأسبوع اللي بعده', 'Next week'),
                        onPressed: () => setState(() => _weekStart = _weekStart.add(const Duration(days: 7))),
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                    ]),
                    Row(children: [
                      for (var i = 0; i < 7; i++)
                        Expanded(child: _DayCell(
                          day: _weekStart.add(Duration(days: i)),
                          count: _rows.where((r) => r['status'] == 'scheduled' && _day(r) == _weekStart.add(Duration(days: i))).length,
                          isToday: _weekStart.add(Duration(days: i)) == today,
                          selected: selected == _weekStart.add(Duration(days: i)),
                          onTap: () => setState(() {
                            final d = _weekStart.add(Duration(days: i));
                            _selected = _selected == d ? null : d;
                          }),
                        )),
                    ]),
                    if (selected != null) ...[
                      ClinicSection(tr('يوم ${fmtDay(selected)}', 'On ${fmtDay(selected)}')),
                      if (selectedList.isEmpty)
                        Text(tr('مفيش إعادات في اليوم ده', 'No re-visits on this day'), style: const TextStyle(color: Colors.grey)),
                      for (final r in selectedList) _tile(r),
                    ],
                    ClinicSection(tr('إعادات النهارده', 'Today’s re-visits'),
                        trailing: Text('${todayList.length}')),
                    if (todayList.isEmpty)
                      Text(tr('مفيش إعادات النهارده', 'No re-visits today'), style: const TextStyle(color: Colors.grey)),
                    for (final r in todayList) _tile(r),
                    ClinicSection(tr('الجاية', 'Coming up'), trailing: Text('${upcoming.length}')),
                    if (upcoming.isEmpty)
                      Text(tr('مفيش إعادات جاية محجوزة', 'No upcoming re-visits'), style: const TextStyle(color: Colors.grey)),
                    for (final r in upcoming) _tile(r),
                    ClinicSection(tr('اللي فاتت وما جاتش', 'Missed'), trailing: Text('${missed.length}')),
                    if (missed.isEmpty)
                      Text(tr('مفيش إعادات فايتة', 'No missed re-visits'), style: const TextStyle(color: Colors.grey)),
                    for (final r in missed) _tile(r),
                  ],
                ),
    );
  }

  Widget _tile(Map<String, dynamic> r) {
    final name = _patients[r['patient_id']]?['patient_name'] as String? ?? '…';
    final avatar = _patients[r['patient_id']]?['avatar_url'] as String?;
    final (label, color) = followupStatusInfo(r['status'] as String?);
    final open = r['status'] == 'scheduled';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: () => _openPatient(r),
        leading: UserAvatar(url: avatar, name: name, radius: 20),
        title: Text(name, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text('${fmtDateTime(_when(r))}${r['prescription_id'] != null ? ' · ${tr('من روشتة', 'From a prescription')}' : ''}'),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          StatusChip(label, color: color),
          if (open)
            Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: tr('ألغي', 'Cancel'),
                onPressed: () => _setStatus(r, 'cancelled'),
                icon: const Icon(Icons.event_busy_rounded),
              ),
              IconButton(
                tooltip: tr('اتعملت', 'Done'),
                onPressed: () => _setStatus(r, 'done'),
                icon: Icon(Icons.task_alt_rounded, color: Tone.green),
              ),
            ]),
        ]),
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({required this.day, required this.count, required this.isToday, required this.selected, required this.onTap});
  final DateTime day;
  final int count;
  final bool isToday;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.all(2),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: selected ? color.withValues(alpha: 0.18) : null,
          border: Border.all(color: isToday ? color : Colors.transparent, width: 1.5),
        ),
        child: Column(children: [
          Text('${day.day}', style: const TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 2),
          Text(count == 0 ? '–' : '$count', style: TextStyle(fontSize: 12, color: count == 0 ? Colors.grey : Tone.teal)),
        ]),
      ),
    );
  }
}
