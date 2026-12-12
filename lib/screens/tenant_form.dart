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
  late final _escMonths = TextEditingController(
      text: ((_t?['escalation_months'] as int?) ?? 0) == 0
          ? ''
          : '${_t!['escalation_months']}');
  late final _escPercent = TextEditingController(
      text: ((_t?['escalation_percent'] as num?) ?? 0) == 0
          ? ''
          : '${_t!['escalation_percent']}'.replaceAll(RegExp(r'\.0$'), ''));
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
      'escalation_months': parseInt(_escMonths.text) ?? 0,
      'escalation_percent':
          double.tryParse(_escPercent.text.replaceAll(',', '.').trim()) ?? 0.0,
      'lease_end_date': _leaseEnd == null ? null : ymd(_leaseEnd!),
    };
    if (_t == null) v['floor_id'] = widget.floorId;

    // Guard against typos such as 1500000 instead of 15000.
    final rent = v['monthly_rent'] as int;
    if (rent >= 500000) {
      final ok = await confirm(
          context,
          'Is the rent really ${fmtMoney(rent)} a month?',
          'That is a very large monthly rent. Please check for an extra zero.',
          yes: 'Yes, it is correct');
      if (!ok) return;
    }

    var mode = 'none';
    DateTime? from;
    final old = _t;
    if (old != null) {
      final oldRent = old['monthly_rent'] as int;
      final rulesChanged = rent != oldRent ||
          (v['escalation_months'] as int) != ((old['escalation_months'] as int?) ?? 0) ||
          ((v['escalation_percent'] as double) -
                      ((old['escalation_percent'] as num?) ?? 0).toDouble())
                  .abs() >
              0.0001;
      if (rulesChanged) {
        final choice = await _askRentMode(oldRent, rent);
        if (choice == null) return; // cancelled
        mode = choice;
        if (choice == 'from') {
          if (!mounted) return;
          final now = today();
          final d = await pickDate(context, now,
              first: DateTime(2000), last: DateTime(now.year + 2, 12, 31));
          if (d == null) return;
          from = d;
        }
      }
    }
    await AppDb.I.saveTenant(_t?['id'] as int?, v, rentMode: mode, from: from);
    if (mounted) Navigator.pop(context, true);
  }

  /// Asks what a changed rent means, so old months are not left with a wrong
  /// amount. Returns 'fix', 'from', or null if cancelled.
  Future<String?> _askRentMode(int oldRent, int newRent) {
    return showDialog<String>(
      context: context,
      builder: (dc) => AlertDialog(
        title: const Text('You changed the rent'),
        content: Text(
            'Starting rent was ${fmtMoney(oldRent)}, now ${fmtMoney(newRent)}.\n\n'
            'What happened?\n\n'
            '• Mistake: the old amount was wrong. Every month is corrected, so your Income totals are fixed too.\n\n'
            '• Real change: the rent went up or down from a month you choose. Earlier months keep the old rent.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dc), child: const Text('Cancel')),
          OutlinedButton(
              onPressed: () => Navigator.pop(dc, 'from'),
              child: const Text('Real change…')),
          FilledButton(
              onPressed: () => Navigator.pop(dc, 'fix'),
              child: const Text('It was a mistake')),
        ],
      ),
    );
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
    final gap = const SizedBox(height: 18);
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
              'Rent rows are created from this date. Pick an EARLIER date to add past months, then open the tenant\'s Rent tab and mark each month received ("Received on a date" for old payments). Pick a later date to skip old months.',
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
          const Text('Automatic rent increase (optional)',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          const Text(
              'Example: every 11 months, 5%. The rent above is the rent on the "Start tracking rent from" date. '
              'Each increase is added on top of the current rent, and new months pick it up automatically.',
              style: TextStyle(color: Colors.grey)),
          gap,
          TextFormField(
              controller: _escMonths,
              decoration: const InputDecoration(
                  labelText: 'Rent goes up every ___ months (leave empty for never)'),
              keyboardType: TextInputType.number,
              validator: _num),
          gap,
          TextFormField(
              controller: _escPercent,
              decoration: const InputDecoration(
                  labelText: 'Increase by ___ %', suffixText: '%'),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              validator: (v) {
                final m = parseInt(_escMonths.text) ?? 0;
                final text = (v ?? '').replaceAll(',', '.').trim();
                final p = double.tryParse(text);
                if (text.isNotEmpty && p == null) return 'Numbers only';
                if (m > 0 && (p == null || p <= 0)) return 'Enter the % increase';
                return null;
              }),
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
