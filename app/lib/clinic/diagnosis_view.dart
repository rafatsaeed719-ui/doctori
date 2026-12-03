import 'package:flutter/material.dart';

import '../core/l10n.dart';
import '../core/live_sync.dart';
import '../core/look3d.dart';
import '../core/supa.dart';
import '../core/widgets.dart';
import 'clinic_shared.dart';

/// Doctor-only tab on the patient file: today's diagnosis notes, the earlier notes, and the visit history.
/// A note is hidden from the patient unless the doctor switches "يظهر للمريض" on.
class DiagnosisView extends StatefulWidget {
  const DiagnosisView({super.key, required this.patientId});
  final String patientId;

  @override
  State<DiagnosisView> createState() => _DiagnosisViewState();
}

class _DiagnosisViewState extends State<DiagnosisView> with LiveReload<DiagnosisView> {
  @override
  void onLiveChange() => _load();

  final _body = TextEditingController();
  List<Map<String, dynamic>> _notes = [];
  List<Map<String, dynamic>> _visits = [];
  bool _visible = false;
  bool _loading = true;
  bool _saving = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final notes = await supa
          .from('diagnosis_notes')
          .select()
          .eq('patient_id', widget.patientId)
          .order('created_at', ascending: false);
      final visits = await supa
          .from('visits')
          .select()
          .eq('patient_id', widget.patientId)
          .order('visit_date', ascending: false)
          .limit(40);
      if (!mounted) return;
      setState(() {
        _notes = List<Map<String, dynamic>>.from(notes);
        _visits = List<Map<String, dynamic>>.from(visits);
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

  Future<void> _add() async {
    final text = _body.text.trim();
    if (text.isEmpty) return;
    final today = isoDate(todayOnly());
    final todayVisit = _visits.where((v) => v['visit_date'] == today && v['status'] != 'cancelled').toList();
    setState(() => _saving = true);
    final ok = await runBusy(context, () async {
      await supa.from('diagnosis_notes').insert({
        'doctor_id': myId,
        'patient_id': widget.patientId,
        'visit_id': todayVisit.isEmpty ? null : todayVisit.first['id'],
        'body': text,
        'visible_to_patient': _visible,
      });
    }, success: tr('الملاحظة اتسجلت ✓', 'Note saved ✓'));
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      _body.clear();
      setState(() => _visible = false);
      _load();
    }
  }

  Future<void> _toggleVisible(Map<String, dynamic> n, bool on) async {
    try {
      await supa.from('diagnosis_notes').update({'visible_to_patient': on, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', n['id']);
      _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _delete(Map<String, dynamic> n) async {
    final yes = await confirmDialog(context,
        title: tr('نمسح الملاحظة؟', 'Delete the note?'),
        body: tr('مش هترجع تاني.', 'This cannot be undone.'),
        confirm: tr('امسح', 'Delete'),
        danger: true);
    if (!yes || !mounted) return;
    await runBusy(context, () async {
      await supa.from('diagnosis_notes').delete().eq('id', n['id']);
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingView();
    if (_error != null) {
      return ErrorView(message: friendlyError(_error!), onRetry: _load, details: errorDetails(_error!));
    }
    final tt = Theme.of(context).textTheme;
    return RefreshList(
      onRefresh: _load,
      children: [
        GlassCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('تشخيص جديد', 'New diagnosis note'), style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            TextField(
              controller: _body,
              minLines: 2,
              maxLines: 6,
              maxLength: 4000,
              decoration: InputDecoration(hintText: tr('اكتب التشخيص أو ملاحظاتك', 'Write the diagnosis or your notes')),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _visible,
              onChanged: (v) => setState(() => _visible = v),
              title: Text(tr('يظهر للمريض', 'Visible to the patient')),
              subtitle: Text(tr('مقفول افتراضياً', 'Off by default')),
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton.icon(
                onPressed: _saving ? null : _add,
                icon: const Icon(Icons.save_rounded),
                label: Text(tr('احفظ', 'Save')),
              ),
            ),
          ]),
        ),
        ClinicSection(tr('ملاحظات التشخيص', 'Diagnosis notes'), trailing: Text('${_notes.length}')),
        if (_notes.isEmpty)
          Text(tr('مفيش ملاحظات لسه', 'No notes yet'), style: const TextStyle(color: Colors.grey)),
        for (final n in _notes)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text(
                      fmtDateTime(DateTime.tryParse('${n['created_at']}') ?? DateTime.now()),
                      style: tt.bodySmall,
                    ),
                  ),
                  IconButton(onPressed: () => _delete(n), icon: const Icon(Icons.delete_outline)),
                ]),
                Text('${n['body']}'),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: n['visible_to_patient'] == true,
                  onChanged: (v) => _toggleVisible(n, v),
                  title: Text(tr('يظهر للمريض', 'Visible to the patient')),
                ),
              ]),
            ),
          ),
        ClinicSection(tr('الزيارات اللي فاتت', 'Past visits'), trailing: Text('${_visits.length}')),
        if (_visits.isEmpty)
          Text(tr('مفيش زيارات لسه', 'No visits yet'), style: const TextStyle(color: Colors.grey)),
        for (final v in _visits)
          Card(
            margin: const EdgeInsets.only(bottom: 6),
            child: ListTile(
              leading: Icon(Icons.event_available_rounded, color: visitKindInfo(v['kind'] as String?).$2),
              title: Text('${v['visit_date']}'),
              subtitle: Text('${money(v['fee'])} ${tr('ج', 'EGP')}'),
              trailing: StatusChip(visitStatusInfo(v['status'] as String?).$1, color: visitStatusInfo(v['status'] as String?).$2),
            ),
          ),
      ],
    );
  }
}
