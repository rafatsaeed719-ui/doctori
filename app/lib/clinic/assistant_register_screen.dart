import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/avatar.dart';
import '../core/l10n.dart';
import '../core/live_sync.dart';
import '../core/look3d.dart';
import '../core/phone.dart';
import '../core/supa.dart';
import '../core/widgets.dart';
import '../doctor/add_patient_screen.dart';
import 'clinic_shared.dart';
import 'staff_messages_screen.dart';

/// Assistant: register today's patients (search or add), and watch the queue update live.
/// The doctor's check-in (✓ = "دخّل المريض") shows up here straight away with a vibration.
class AssistantRegisterScreen extends StatefulWidget {
  const AssistantRegisterScreen({super.key});

  @override
  State<AssistantRegisterScreen> createState() => _AssistantRegisterScreenState();
}

class _AssistantRegisterScreenState extends State<AssistantRegisterScreen> with LiveReload<AssistantRegisterScreen> {
  @override
  void onLiveChange() => _load();

  final _search = TextEditingController();
  Map<String, Map<String, dynamic>> _patients = {};
  List<Map<String, dynamic>> _visits = [];
  Object? _error;
  bool _loading = true;
  bool _firstLoad = true;
  Set<String> _calledSeen = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final patients = await linkedPatients();
      final visits = await todaysVisits();
      if (!mounted) return;
      final calledNow = {for (final v in visits) if (v['status'] == 'called') v['id'] as String};
      if (!_firstLoad && calledNow.difference(_calledSeen).isNotEmpty) {
        HapticFeedback.heavyImpact();
      }
      _calledSeen = calledNow;
      _firstLoad = false;
      setState(() {
        _patients = patients;
        _visits = visits;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _register(Map<String, dynamic> p) async {
    final name = p['patient_name'] as String? ?? '';
    final alreadyToday = _visits.any((v) =>
        v['patient_id'] == p['patient_id'] && (v['status'] == 'waiting' || v['status'] == 'called'));
    if (alreadyToday) {
      final yes = await confirmDialog(context,
          title: tr('مسجل النهارده بالفعل', 'Already registered today'),
          body: tr('$name لسه في الطابور. تسجله تاني؟', '$name is still in the queue. Register again?'),
          confirm: tr('سجّل تاني', 'Register again'));
      if (!yes || !mounted) return;
    }
    final doctorId = actingDoctorId();
    Map<String, dynamic>? row;
    final ok = await runBusy(context, () async {
      row = await supa
          .from('visits')
          .insert({'doctor_id': doctorId, 'patient_id': p['patient_id']})
          .select()
          .single();
    });
    if (!ok || row == null || !mounted) return;
    HapticFeedback.mediumImpact();
    final r = row!;
    final kind = visitKindInfo(r['kind'] as String?).$1;
    final fee = money(r['fee']);
    showMessage(context, '${tr('تم التسجيل', 'Registered')} · #${r['queue_no']} · $kind · $fee ${tr('ج', 'EGP')}');
    _search.clear();
    setState(() {});
    _load();
  }

  Future<void> _addNew() async {
    final added = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const AddPatientScreen()));
    if (added == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final matches = q.isEmpty
        ? <Map<String, dynamic>>[]
        : _patients.values.where((p) {
            final name = (p['patient_name'] as String? ?? '').toLowerCase();
            final phone = (p['phone'] as String? ?? '').toLowerCase();
            return name.contains(q) || phone.contains(q);
          }).take(8).toList();
    final tt = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('تسجيل المرضى', 'Register patients')),
        actions: [
          IconButton(
            tooltip: tr('رسايل للدكتور', 'Messages to doctor'),
            icon: const Icon(Icons.forum_rounded),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StaffMessagesScreen())),
          ),
        ],
      ),
      body: _loading
          ? const LoadingView()
          : _error != null
              ? ErrorView(message: friendlyError(_error!), onRetry: _load, details: errorDetails(_error!))
              : RefreshList(
                  onRefresh: _load,
                  children: [
                    GlassCard(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        TextField(
                          controller: _search,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search_rounded),
                            labelText: tr('ابحث بالاسم أو الموبايل', 'Search by name or phone'),
                            suffixIcon: _search.text.isEmpty
                                ? null
                                : IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _search.clear())),
                          ),
                        ),
                        if (q.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          if (matches.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(children: [
                                Text(tr('المريض ده مش في قايمتك.', 'This patient is not in your list.'), style: tt.bodyMedium),
                                const SizedBox(height: 8),
                                if (can('add_patients'))
                                  FilledButton.icon(
                                    onPressed: _addNew,
                                    icon: const Icon(Icons.person_add_alt_1_rounded),
                                    label: Text(tr('إضافة مريض جديد', 'Add new patient')),
                                  )
                                else
                                  Text(tr('اطلب من الدكتور صلاحية إضافة مرضى.', 'Ask the doctor for permission to add patients.'),
                                      style: tt.bodySmall),
                              ]),
                            )
                          else
                            for (final p in matches)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: UserAvatar(
                                    url: p['avatar_url'] as String?, name: p['patient_name'] as String?, radius: 20),
                                title: Text(p['patient_name'] as String? ?? '',
                                    style: const TextStyle(fontWeight: FontWeight.w800)),
                                subtitle: Text(displayPhone(p['phone'] as String?)),
                                trailing: FilledButton(onPressed: () => _register(p), child: Text(tr('سجّل', 'Register'))),
                              ),
                        ],
                      ]),
                    ),
                    ClinicSection(tr('تسجيلات النهارده', 'Today’s registrations'),
                        trailing: Text('${_visits.length}', style: tt.titleMedium)),
                    if (_visits.isEmpty)
                      EmptyView(
                        icon: Icons.how_to_reg_rounded,
                        title: tr('مفيش تسجيلات النهارده لسه', 'No registrations today yet'),
                        subtitle: tr('ابحث عن المريض فوق وسجّله', 'Search for a patient above to register them'),
                      ),
                    for (final v in _visits) _VisitRow(visit: v, name: _patients[v['patient_id']]?['patient_name'] as String?),
                  ],
                ),
    );
  }
}

class _VisitRow extends StatelessWidget {
  const _VisitRow({required this.visit, this.name});
  final Map<String, dynamic> visit;
  final String? name;

  @override
  Widget build(BuildContext context) {
    final status = visit['status'] as String?;
    final called = status == 'called';
    final (kindLabel, kindColor) = visitKindInfo(visit['kind'] as String?);
    final (statusLabel, statusColor) = visitStatusInfo(status);
    return Card(
      color: called ? Tone.green.withValues(alpha: 0.12) : null,
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(radius: 16, child: Text('${visit['queue_no'] ?? '-'}')),
            const SizedBox(width: 10),
            Expanded(
              child: Text(name ?? '…', style: const TextStyle(fontWeight: FontWeight.w800), overflow: TextOverflow.ellipsis),
            ),
            StatusChip(kindLabel, color: kindColor),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            StatusChip(statusLabel, color: statusColor),
            const Spacer(),
            Text('${money(visit['fee'])} ${tr('ج', 'EGP')}'),
          ]),
          if (called) ...[
            const SizedBox(height: 8),
            Row(children: [
              Icon(Icons.check_circle_rounded, color: Tone.green),
              const SizedBox(width: 6),
              Text(tr('دخّل المريض', 'Go ahead, send them in'),
                  style: TextStyle(color: Tone.green, fontWeight: FontWeight.w900)),
            ]),
          ],
        ]),
      ),
    );
  }
}
