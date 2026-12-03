import 'package:flutter/material.dart';

import '../core/l10n.dart';
import '../core/look3d.dart';
import '../core/supa.dart';
import '../core/widgets.dart';
import '../patient/meds_screen.dart' show medFormInfo, rxDrugForms;

/// The doctor's medicine list. The prescription form suggests from it as the doctor types,
/// and fills in the form, dose and strips automatically.
class DrugsScreen extends StatefulWidget {
  const DrugsScreen({super.key});

  @override
  State<DrugsScreen> createState() => _DrugsScreenState();
}

class _DrugsScreenState extends State<DrugsScreen> {
  List<Map<String, dynamic>> _drugs = [];
  final _search = TextEditingController();
  Object? _error;
  bool _loading = true;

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
      final rows = await supa.from('drugs').select().eq('doctor_id', myId).order('name');
      if (!mounted) return;
      setState(() {
        _drugs = List<Map<String, dynamic>>.from(rows);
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

  Future<void> _edit([Map<String, dynamic>? existing]) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _DrugDialog(existing: existing),
    );
    if (result == null || !mounted) return;
    final ok = await runBusy(context, () async {
      if (existing == null) {
        await supa.from('drugs').insert({...result, 'doctor_id': myId});
      } else {
        await supa.from('drugs').update(result).eq('id', existing['id']);
      }
    }, success: tr('اتحفظ ✓', 'Saved ✓'));
    if (ok) _load();
  }

  Future<void> _delete(Map<String, dynamic> d) async {
    final yes = await confirmDialog(context,
        title: tr('نمسح الدوا من القايمة؟', 'Remove this medicine?'),
        body: '${d['name']}',
        confirm: tr('امسح', 'Delete'),
        danger: true);
    if (!yes || !mounted) return;
    final ok = await runBusy(context, () async {
      await supa.from('drugs').delete().eq('id', d['id']);
    });
    if (ok) _load();
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final shown = q.isEmpty ? _drugs : _drugs.where((d) => '${d['name']}'.toLowerCase().contains(q)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(tr('قايمة الأدوية', 'Medicine list'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add_rounded),
        label: Text(tr('دوا جديد', 'New medicine')),
      ),
      body: _loading
          ? const LoadingView()
          : _error != null
              ? ErrorView(message: friendlyError(_error!), onRetry: _load, details: errorDetails(_error!))
              : RefreshList(
                  onRefresh: _load,
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 100),
                  children: [
                    TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        labelText: tr('ابحث في الأدوية', 'Search medicines'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (_drugs.isEmpty)
                      EmptyView(
                        icon: Icons.medication_rounded,
                        title: tr('القايمة فاضية', 'The list is empty'),
                        subtitle: tr('ضيف الأدوية اللي بتكتبها كتير، وهتظهر في الروشتة', 'Add the medicines you prescribe often'),
                      ),
                    for (final d in shown)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          onTap: () => _edit(d),
                          leading: Icon3D(null, color: Tone.purple, size: 40, emoji: medFormInfo(d['form'] as String?).$1),
                          title: Text('${d['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text([
                            medFormInfo(d['form'] as String?).$2,
                            if ((d['default_dose'] as String?)?.isNotEmpty == true) d['default_dose'],
                            if (d['sold_in_strips'] == true) tr('بالشرايط', 'By strip'),
                          ].join(' · ')),
                          trailing: IconButton(onPressed: () => _delete(d), icon: const Icon(Icons.delete_outline)),
                        ),
                      ),
                  ],
                ),
    );
  }
}

class _DrugDialog extends StatefulWidget {
  const _DrugDialog({this.existing});
  final Map<String, dynamic>? existing;

  @override
  State<_DrugDialog> createState() => _DrugDialogState();
}

class _DrugDialogState extends State<_DrugDialog> {
  late final _name = TextEditingController(text: widget.existing?['name'] as String?);
  late final _dose = TextEditingController(text: widget.existing?['default_dose'] as String?);
  late final _strips = TextEditingController(text: '${widget.existing?['default_strips'] ?? 1}');
  late String _form = (widget.existing?['form'] as String?) ?? 'tablet';
  late bool _sold = widget.existing?['sold_in_strips'] == true;

  @override
  void dispose() {
    _name.dispose();
    _dose.dispose();
    _strips.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.length < 2) {
      showMessage(context, tr('اكتب اسم الدوا', 'Enter the medicine name'), error: true);
      return;
    }
    Navigator.pop(context, {
      'name': name,
      'form': _form,
      'default_dose': _dose.text.trim().isEmpty ? null : _dose.text.trim(),
      'sold_in_strips': _sold,
      'default_strips': _sold ? (int.tryParse(_strips.text.trim()) ?? 1) : null,
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? tr('دوا جديد', 'New medicine') : tr('تعديل الدوا', 'Edit medicine')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: _name, maxLength: 150, decoration: InputDecoration(labelText: tr('اسم الدوا', 'Name'))),
          DropdownButtonFormField<String>(
            initialValue: rxDrugForms.contains(_form) ? _form : 'other',
            decoration: InputDecoration(labelText: tr('الشكل', 'Form')),
            items: [
              for (final f in rxDrugForms)
                DropdownMenuItem(value: f, child: Text('${medFormInfo(f).$1} ${medFormInfo(f).$2}')),
            ],
            onChanged: (v) => setState(() => _form = v ?? _form),
          ),
          TextField(controller: _dose, maxLength: 300,
              decoration: InputDecoration(labelText: tr('الجرعة الافتراضية', 'Default dose'),
                  hintText: tr('قرص كل 12 ساعة بعد الأكل', 'One tablet every 12 h after food'))),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _sold,
            onChanged: (v) => setState(() => _sold = v),
            title: Text(tr('بيتباع شرايط؟', 'Sold by strip?')),
          ),
          if (_sold)
            TextField(controller: _strips, keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: tr('عدد الشرايط الافتراضي', 'Default strips'))),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
        FilledButton(onPressed: _save, child: Text(tr('احفظ', 'Save'))),
      ],
    );
  }
}
