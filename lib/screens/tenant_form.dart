import 'package:flutter/material.dart';

import '../db.dart';
import '../util.dart';

/// Add or edit a tenant.
class TenantFormScreen extends StatefulWidget {
  final int? floorId; // when adding
  final Rec? tenant; // when editing
  const TenantFormScreen({super.key, this.floorId, this.tenant});
  @override
  State<TenantFormScreen> createState() => _TenantFormScreenState();
}

class _TenantFormScreenState extends State<TenantFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: _t?['name'] as String?);
  late final _phone = TextEditingController(text: _t?['phone'] as String?);
  late final _rent = TextEditingController(text: _t?['monthly_rent']?.toString());
  late final _advance =
      TextEditingController(text: (_t?['advance_amount'] ?? 0).toString());
  late final _feeValue =
      TextEditingController(text: (_t?['late_fee_value'] ?? 0).toString());
  late final _grace =
      TextEditingController(text: (_t?['grace_days'] ?? 0).toString());
  late DateTime _moveIn = _t == null
      ? today()
      : parseYmd(_t!['move_in_date'] as String);
  late DateTime _rentStart = _t == null
      ? today()
      : parseYmd(_t!['rent_start_date'] as String);
  DateTime? _leaseEnd;
  late int _dueDay = (_t?['due_day'] as int?) ?? 5;
  late String _feeType = (_t?['late_fee_type'] as String?) ?? 'none';

  Rec? get _t => widget.tenant;

  @override
  void initState() {
    super.initState();
    final le = _t?['lease_end_date'] as String?;
    if (le != null) _leaseEnd = parseYmd(le);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final v = <String, Object?>{
      'name': _name.text.trim(),
      'phone': _phone.text.trim(),
      'move_in_date': ymd(_moveIn),
      'rent_start_date': ymd(_rentStart),
      'monthly_rent': parseInt(_rent.text)!,
      'advance_amount': parseInt(_advance.text) ?? 0,
      'due_day': _dueDay,
      'late_fee_type': _feeType,
      'late_fee_value': _feeType == 'none' ? 0 : (parseInt(_feeValue.text) ?? 0),
      'grace_days': parseInt(_grace.text) ?? 0,
      'lease_end_date': _leaseEnd == null ? null : ymd(_leaseEnd!),
    };
    if (_t == null) v['floor_id'] = widget.floorId;
    await AppDb.I.saveTenant(_t?['id'] as int?, v);
    if (mounted) Navigator.pop(context, true);
  }

  String? _req(String? v) => (v == null || v.trim().isEmpty) ? 'Please fill this in' : null;
  String? _num(String? v) =>
      (v == null || v.trim().isEmpty || parseInt(v) != null) ? null : 'Numbers only';

  Widget _dateTile(String label, DateTime? d, ValueChanged<DateTime?> set,
      {bool clearable = false}) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(d == null ? 'Not set' : fmtDate(ymd(d)),
          style: const TextStyle(fontSize: 16)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (clearable && d != null)
          IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() => set(null))),
        const Icon(Icons.calendar_today),
      ]),
      onTap: () async {
        final r = await pickDate(context, d ?? today());
        if (r != null) setState(() => set(r));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final gap = const SizedBox(height: 12);
    return Scaffold(
      appBar: AppBar(title: Text(_t == null ? 'Add tenant' : 'Edit tenant')),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Tenant name'),
              textCapitalization: TextCapitalization.words,
              validator: _req),
          gap,
          TextFormField(
              controller: _phone,
              decoration: const InputDecoration(labelText: 'Phone number'),
              keyboardType: TextInputType.phone),
          gap,
          _dateTile('Move-in date', _moveIn, (d) {
            final changed = d != null && ymd(_rentStart) == ymd(_moveIn);
            _moveIn = d!;
            if (changed) _rentStart = d; // keep in step unless changed by hand
          }),
          _dateTile('Start tracking rent from', _rentStart, (d) => _rentStart = d!),
          const Text(
              'Rent rows are created from this date. Choose a later date if you do not want old months.',
              style: TextStyle(color: Colors.grey)),
          gap,
          TextFormField(
              controller: _rent,
              decoration: const InputDecoration(
                  labelText: 'Monthly rent (₹)', prefixText: '₹ '),
              keyboardType: TextInputType.number,
              validator: (v) =>
                  parseInt(v ?? '') == null ? 'Enter the monthly rent' : null),
          gap,
          TextFormField(
              controller: _advance,
              decoration: const InputDecoration(
                  labelText: 'Advance / deposit paid (₹)', prefixText: '₹ '),
              keyboardType: TextInputType.number,
              validator: _num),
          gap,
          DropdownButtonFormField<int>(
            value: _dueDay,
            decoration: const InputDecoration(
                labelText: 'Last day to pay rent each month'),
            items: [
              for (var d = 1; d <= 31; d++)
                DropdownMenuItem(value: d, child: Text('Day $d of the month'))
            ],
            onChanged: (v) => setState(() => _dueDay = v!),
          ),
          gap,
          _dateTile('Lease end date (optional)', _leaseEnd, (d) => _leaseEnd = d,
              clearable: true),
          const Divider(height: 32),
          const Text('Late fee (optional)',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          gap,
          DropdownButtonFormField<String>(
            value: _feeType,
            decoration: const InputDecoration(labelText: 'Late fee rule'),
            items: const [
              DropdownMenuItem(value: 'none', child: Text('No late fee')),
              DropdownMenuItem(value: 'flat', child: Text('One flat amount')),
              DropdownMenuItem(value: 'per_day', child: Text('Amount for every late day')),
            ],
            onChanged: (v) => setState(() => _feeType = v!),
          ),
          if (_feeType != 'none') ...[
            gap,
            TextFormField(
                controller: _feeValue,
                decoration: const InputDecoration(
                    labelText: 'Late fee amount (₹)', prefixText: '₹ '),
                keyboardType: TextInputType.number,
                validator: _num),
            gap,
            TextFormField(
                controller: _grace,
                decoration: const InputDecoration(
                    labelText: 'Grace days (no fee for these days)'),
                keyboardType: TextInputType.number,
                validator: _num),
          ],
          const SizedBox(height: 24),
          FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.check),
              label: const Text('Save tenant')),
          const SizedBox(height: 24),
        ]),
      ),
    );
  }
}
