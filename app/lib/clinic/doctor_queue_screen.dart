import 'dart:async';

import 'package:flutter/material.dart';

import '../core/avatar.dart';
import '../core/l10n.dart';
import '../core/live_sync.dart';
import '../core/look3d.dart';
import '../core/phone.dart';
import '../core/supa.dart';
import '../core/widgets.dart';
import '../doctor/patient_file_screen.dart';
import 'clinic_shared.dart';
import 'staff_messages_screen.dart';

/// The doctor's home screen for the day: today's queue, live.
/// ✓ on a row = "دخّل المريض" (the assistant sees it immediately). "خلّص" closes the visit.
class DoctorQueueScreen extends StatefulWidget {
  const DoctorQueueScreen({super.key});

  @override
  State<DoctorQueueScreen> createState() => _DoctorQueueScreenState();
}

class _DoctorQueueScreenState extends State<DoctorQueueScreen> with LiveReload<DoctorQueueScreen> {
  @override
  void onLiveChange() => _load();

  Map<String, Map<String, dynamic>> _patients = {};
  List<Map<String, dynamic>> _visits = [];
  int _unread = 0;
  Object? _error;
  bool _loading = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    // Safety net in case a live ping is missed.
    _timer = Timer.periodic(const Duration(seconds: 45), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final patients = await linkedPatients();
      final visits = await todaysVisits();
      final msgs = await supa
          .from('staff_messages')
          .select('id, sender_id')
          .eq('doctor_id', myId)
          .eq('status', 'unread');
      final unread = List<Map<String, dynamic>>.from(msgs).where((m) => m['sender_id'] != myId).length;
      if (!mounted) return;
      setState(() {
        _patients = patients;
        _visits = visits;
        _unread = unread;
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

  Future<void> _setStatus(Map<String, dynamic> v, String status) async {
    final before = v['status'];
    setState(() => v['status'] = status);
    try {
      await supa.from('visits').update({'status': status}).eq('id', v['id']);
    } catch (e) {
      if (mounted) {
        setState(() => v['status'] = before);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  void _openPatient(Map<String, dynamic> v) {
    final p = _patients[v['patient_id']];
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PatientFileScreen(patient: {
          'patient_id': v['patient_id'],
          'patient_name': p?['patient_name'] ?? '',
          'phone': p?['phone'],
          'link_id': null,
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visits = _visits.where((v) => v['kind'] == 'visit' && v['status'] != 'cancelled').length;
    final revisits = _visits.where((v) => v['kind'] == 'revisit' && v['status'] != 'cancelled').length;
    final waiting = _visits.where((v) => v['status'] == 'waiting' || v['status'] == 'called').length;
    final live = _visits.where((v) => v['status'] != 'cancelled').toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('طابور النهارده', 'Today’s queue')),
        actions: [
          IconButton(
            tooltip: tr('رسايل الأسستنت', 'Assistant messages'),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const StaffMessagesScreen()));
              _load();
            },
            icon: Badge(
              isLabelVisible: _unread > 0,
              label: Text('$_unread'),
              child: const Icon(Icons.forum_rounded),
            ),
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
                    Row(children: [
                      CountBox(label: tr('كشوفات', 'Visits'), value: '$visits', color: Tone.blue),
                      const SizedBox(width: 8),
                      CountBox(label: tr('إعادات', 'Re-visits'), value: '$revisits', color: Tone.teal),
                      const SizedBox(width: 8),
                      CountBox(label: tr('منتظرين', 'Waiting'), value: '$waiting', color: Tone.orange),
                    ]),
                    const SizedBox(height: 8),
                    if (live.isEmpty)
                      EmptyView(
                        icon: Icons.groups_rounded,
                        title: tr('الطابور فاضي النهارده', 'The queue is empty today'),
                        subtitle: tr('المساعد بيسجّل المرضى وهيظهروا هنا لحظياً', 'Your assistant registers patients and they appear here live'),
                      ),
                    for (final v in live) _QueueRow(
                      visit: v,
                      name: _patients[v['patient_id']]?['patient_name'] as String?,
                      avatar: _patients[v['patient_id']]?['avatar_url'] as String?,
                      phone: _patients[v['patient_id']]?['phone'] as String?,
                      onCheck: (on) => _setStatus(v, on ? 'called' : 'waiting'),
                      onDone: () => _setStatus(v, 'done'),
                      onOpen: () => _openPatient(v),
                    ),
                  ],
                ),
    );
  }
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    required this.visit,
    this.name,
    this.avatar,
    this.phone,
    required this.onCheck,
    required this.onDone,
    required this.onOpen,
  });

  final Map<String, dynamic> visit;
  final String? name;
  final String? avatar;
  final String? phone;
  final ValueChanged<bool> onCheck;
  final VoidCallback onDone;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final status = visit['status'] as String?;
    final done = status == 'done';
    final checked = status == 'called' || done;
    final (kindLabel, kindColor) = visitKindInfo(visit['kind'] as String?);
    return Opacity(
      opacity: done ? 0.6 : 1,
      child: Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
          child: Column(children: [
            Row(children: [
              CircleAvatar(radius: 18, child: Text('${visit['queue_no'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.w900))),
              const SizedBox(width: 8),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: onOpen,
                  child: Row(children: [
                    UserAvatar(url: avatar, name: name, radius: 18),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(name ?? '…', maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800)),
                        if (phone != null)
                          Text(displayPhone(phone), style: Theme.of(context).textTheme.bodySmall),
                      ]),
                    ),
                  ]),
                ),
              ),
              StatusChip(kindLabel, color: kindColor),
              Checkbox(
                value: checked,
                onChanged: done ? null : (v) => onCheck(v ?? false),
              ),
            ]),
            Row(children: [
              const SizedBox(width: 44),
              StatusChip(visitStatusInfo(status).$1, color: visitStatusInfo(status).$2),
              const Spacer(),
              if (!done)
                TextButton.icon(
                  onPressed: onDone,
                  icon: const Icon(Icons.done_all_rounded, size: 18),
                  label: Text(tr('خلّص', 'Done')),
                ),
            ]),
          ]),
        ),
      ),
    );
  }
}
