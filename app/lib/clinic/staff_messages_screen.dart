import 'package:flutter/material.dart';

import '../core/l10n.dart';
import '../core/live_sync.dart';
import '../core/look3d.dart';
import '../core/supa.dart';
import '../core/widgets.dart';
import 'clinic_shared.dart';

/// Messages between the doctor and the assistant(s).
/// Assistant: sends a note, or a request that needs approval.
/// Doctor: reads, replies, and approves or rejects requests (the decision reaches the assistant live).
class StaffMessagesScreen extends StatefulWidget {
  const StaffMessagesScreen({super.key});

  @override
  State<StaffMessagesScreen> createState() => _StaffMessagesScreenState();
}

class _StaffMessagesScreenState extends State<StaffMessagesScreen> with LiveReload<StaffMessagesScreen> {
  @override
  void onLiveChange() => _load();

  final _body = TextEditingController();
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  Object? _error;
  String _kind = 'note';
  Map<String, dynamic>? _replyTo;

  bool get _isDoctor => !isAssistant;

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
      final rows = await supa
          .from('staff_messages')
          .select()
          .eq('doctor_id', actingDoctorId())
          .order('created_at', ascending: false)
          .limit(150);
      final list = List<Map<String, dynamic>>.from(rows);
      if (_isDoctor) {
        // The doctor opened the inbox: everything from the assistant counts as read now.
        final unread = [
          for (final m in list)
            if (m['status'] == 'unread' && m['sender_id'] != myId) m['id'] as String
        ];
        if (unread.isNotEmpty) {
          await supa
              .from('staff_messages')
              .update({'status': 'read', 'read_at': DateTime.now().toUtc().toIso8601String()})
              .inFilter('id', unread);
        }
      }
      if (!mounted) return;
      setState(() {
        _rows = list;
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

  Future<void> _send() async {
    final text = _body.text.trim();
    if (text.length < 2) return;
    final doctorId = actingDoctorId();
    final ok = await runBusy(context, () async {
      await supa.from('staff_messages').insert({
        'doctor_id': doctorId,
        'sender_id': myId,
        'kind': _isDoctor ? 'note' : _kind,
        'body': text,
        if (_replyTo != null) 'parent_id': _replyTo!['id'],
      });
    });
    if (ok && mounted) {
      _body.clear();
      setState(() => _replyTo = null);
      _load();
    }
  }

  Future<void> _decide(Map<String, dynamic> m, String status) async {
    await runBusy(
      context,
      () async {
        await supa
            .from('staff_messages')
            .update({'status': status, 'decided_at': DateTime.now().toUtc().toIso8601String()})
            .eq('id', m['id']);
      },
      success: status == 'approved' ? tr('تم القبول ✓', 'Approved ✓') : tr('تم الرفض', 'Rejected'),
    );
    _load();
  }

  String _who(Map<String, dynamic> m) {
    if (m['sender_id'] == myId) return tr('أنا', 'Me');
    return _isDoctor ? tr('الأسستنت', 'Assistant') : tr('الدكتور', 'Doctor');
  }

  @override
  Widget build(BuildContext context) {
    final byId = {for (final m in _rows) m['id'] as String: m};
    return Scaffold(
      appBar: AppBar(title: Text(tr('رسايل الفريق', 'Team messages'))),
      body: Column(children: [
        Expanded(
          child: _loading
              ? const LoadingView()
              : _error != null
                  ? ErrorView(message: friendlyError(_error!), onRetry: _load, details: errorDetails(_error!))
                  : RefreshList(
                      onRefresh: _load,
                      children: [
                        if (_rows.isEmpty)
                          EmptyView(
                            icon: Icons.forum_outlined,
                            title: tr('مفيش رسايل لسه', 'No messages yet'),
                            subtitle: tr('ابعت ملحوظة أو طلب تحت', 'Send a note or a request below'),
                          ),
                        for (final m in _rows)
                          _MessageCard(
                            message: m,
                            who: _who(m),
                            isDoctor: _isDoctor,
                            parentText: byId[m['parent_id']]?['body'] as String?,
                            onApprove: () => _decide(m, 'approved'),
                            onReject: () => _decide(m, 'rejected'),
                            onReply: () => setState(() => _replyTo = m),
                          ),
                        const SizedBox(height: 8),
                      ],
                    ),
        ),
        SafeArea(
          top: false,
          child: Material(
            elevation: 8,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (_replyTo != null)
                  Row(children: [
                    const Icon(Icons.reply_rounded, size: 18),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text('${tr('رد على', 'Replying to')}: ${_replyTo!['body']}',
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    IconButton(onPressed: () => setState(() => _replyTo = null), icon: const Icon(Icons.close, size: 18)),
                  ]),
                if (!_isDoctor)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Wrap(spacing: 8, children: [
                      ChoiceChip(
                        label: Text(tr('ملحوظة', 'Note')),
                        selected: _kind == 'note',
                        onSelected: (_) => setState(() => _kind = 'note'),
                      ),
                      ChoiceChip(
                        label: Text(tr('طلب يحتاج قبول', 'Request needs approval')),
                        selected: _kind == 'request',
                        onSelected: (_) => setState(() => _kind = 'request'),
                      ),
                    ]),
                  ),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _body,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 2000,
                      decoration: InputDecoration(
                        hintText: _isDoctor ? tr('اكتب ردك...', 'Write a reply...') : tr('اكتب رسالتك...', 'Write a message...'),
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(onPressed: _send, icon: const Icon(Icons.send_rounded)),
                ]),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({
    required this.message,
    required this.who,
    required this.isDoctor,
    this.parentText,
    required this.onApprove,
    required this.onReject,
    required this.onReply,
  });

  final Map<String, dynamic> message;
  final String who;
  final bool isDoctor;
  final String? parentText;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onReply;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final isRequest = m['kind'] == 'request';
    final status = m['status'] as String?;
    final decided = status == 'approved' || status == 'rejected';
    final (statusLabel, statusColor) = switch (status) {
      'approved' => (tr('اتقبل', 'Approved'), Tone.green),
      'rejected' => (tr('اترفض', 'Rejected'), Tone.red),
      'unread' => (tr('جديد', 'New'), Tone.blue),
      _ => (tr('اتقري', 'Read'), Colors.grey),
    };
    final created = DateTime.tryParse('${m['created_at']}');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(who, style: const TextStyle(fontWeight: FontWeight.w800))),
            if (created != null) Text(fmtDateTime(created), style: Theme.of(context).textTheme.bodySmall),
          ]),
          if (parentText != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(parentText!, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall),
            ),
          ],
          const SizedBox(height: 6),
          Text(m['body'] as String? ?? ''),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (isRequest) StatusChip(tr('طلب', 'Request'), color: Tone.purple),
            StatusChip(statusLabel, color: statusColor),
            if (isDoctor && isRequest && !decided) ...[
              OutlinedButton.icon(onPressed: onReject, icon: const Icon(Icons.close, size: 16), label: Text(tr('ارفض', 'Reject'))),
              FilledButton.icon(onPressed: onApprove, icon: const Icon(Icons.check, size: 16), label: Text(tr('اقبل', 'Approve'))),
            ],
            if (isDoctor)
              TextButton.icon(onPressed: onReply, icon: const Icon(Icons.reply_rounded, size: 16), label: Text(tr('رد', 'Reply'))),
          ]),
        ]),
      ),
    );
  }
}
