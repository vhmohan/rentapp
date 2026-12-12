import 'package:flutter/material.dart';

import '../db.dart';
import '../logic.dart';
import '../util.dart';
import 'tenant_form.dart';

int _esc(Rec t) => (t['escalation_months'] as int?) ?? 0;
double _pct(Rec t) => ((t['escalation_percent'] as num?) ?? 0).toDouble();

/// How a payment was made (common in India). The key is stored in the database.
const kPayMethods = {
  'cash': 'Cash',
  'upi': 'UPI',
  'bank': 'Bank transfer',
  'cheque': 'Cheque',
  'other': 'Other',
};

/// What rent should be due in a month, from the tenant's rules and any real
/// rent changes. Same calculation the database uses.
int rentInMonth(Rec t, List<RentChange> changes, int year, int month) =>
    rentDueFor(
        baseRent: t['monthly_rent'] as int,
        start: parseYmd(t['rent_start_date'] as String),
        changes: changes,
        year: year,
        month: month,
        everyMonths: _esc(t),
        percent: _pct(t));

/// This month's rent as stored on the tenant's list row (falls back to the
/// starting rent when there is no row for this month yet).
int currentRent(Rec t) => (t['cur_due'] as int?) ?? (t['monthly_rent'] as int);

/// "5% every 11 months", or null when the tenant has no automatic increase.
String? rentIncreaseRule(Rec t) {
  if (_esc(t) <= 0 || _pct(t) <= 0) return null;
  final p = _pct(t);
  final ps = p == p.roundToDouble() ? p.toStringAsFixed(0) : '$p';
  return '$ps% every ${_esc(t)} month${_esc(t) == 1 ? '' : 's'}';
}

/// "Next increase: Dec 2026 → ₹15,750", or null when there is no increase rule.
String? rentIncreaseNext(Rec t, List<RentChange> changes) {
  if (rentIncreaseRule(t) == null) return null;
  // Increases count from the latest real rent change, else the start date.
  var s = parseYmd(t['rent_start_date'] as String);
  final now = today();
  for (final c in changes) {
    if (!c.from.isAfter(now)) s = c.from;
  }
  final next = nextIncreaseMonth(s, now, _esc(t));
  return 'Next increase: ${monthNames[next.month - 1]} ${next.year} → '
      '${fmtMoney(rentInMonth(t, changes, next.year, next.month))}';
}

/// Pop-up to add or edit one payment. Returns the fields, `{'delete': true}`
/// when Delete was pressed, or null when cancelled.
Future<Map<String, Object?>?> showPaymentDialog(BuildContext c,
    {required int suggested, Rec? payment}) {
  final amount = TextEditingController(
      text: payment == null
          ? (suggested > 0 ? '$suggested' : '')
          : '${payment['amount']}');
  final ref = TextEditingController(text: (payment?['reference'] as String?) ?? '');
  final note = TextEditingController(text: (payment?['note'] as String?) ?? '');
  var date = payment == null ? today() : parseYmd(payment['paid_on'] as String);
  var method = (payment?['method'] as String?) ?? '';
  final form = GlobalKey<FormState>();
  return showDialog<Map<String, Object?>>(
    context: c,
    builder: (dc) => StatefulBuilder(
      builder: (dc, setS) => AlertDialog(
        title: Text(payment == null ? 'Add a payment' : 'Edit payment'),
        content: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    controller: amount,
                    decoration: const InputDecoration(
                        labelText: 'Amount received (₹)', prefixText: '₹ '),
                    keyboardType: TextInputType.number,
                    validator: (v) {
                      final n = parseInt(v ?? '');
                      return (n == null || n <= 0) ? 'Enter the amount' : null;
                    },
                  ),
                  const SizedBox(height: 14),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Date received'),
                    subtitle: Text(fmtDate(ymd(date))),
                    trailing: const Icon(Icons.calendar_today),
                    onTap: () async {
                      final d = await pickDate(dc, date,
                          last: date.isAfter(today()) ? date : today());
                      if (d != null) setS(() => date = d);
                    },
                  ),
                  const SizedBox(height: 6),
                  const Text('How was it paid?'),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final e in kPayMethods.entries)
                      ChoiceChip(
                        label: Text(e.value),
                        selected: method == e.key,
                        onSelected: (_) =>
                            setS(() => method = method == e.key ? '' : e.key),
                      ),
                  ]),
                  const SizedBox(height: 14),
                  TextFormField(
                      controller: ref,
                      decoration: const InputDecoration(
                          labelText: 'UPI ref / UTR / cheque no. (optional)')),
                  const SizedBox(height: 14),
                  TextFormField(
                      controller: note,
                      decoration:
                          const InputDecoration(labelText: 'Note (optional)')),
                ]),
          ),
        ),
        actions: [
          if (payment != null)
            TextButton(
                onPressed: () => Navigator.pop(dc, {'delete': true}),
                child: Text('Delete', style: TextStyle(color: Colors.red.shade700))),
          TextButton(onPressed: () => Navigator.pop(dc), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              Navigator.pop(dc, {
                'amount': parseInt(amount.text)!,
                'paid_on': ymd(date),
                'method': method,
                'reference': ref.text.trim(),
                'note': note.text.trim(),
              });
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}

/// One tenant: rent month-by-month, ID documents, details.
class TenantScreen extends StatefulWidget {
  final int tenantId;
  const TenantScreen({super.key, required this.tenantId});
  @override
  State<TenantScreen> createState() => _TenantScreenState();
}

class _TenantScreenState extends State<TenantScreen> {
  Rec? _t;
  List<Rec> _ledger = [], _docs = [];
  List<RentChange> _changes = [];
  Map<int, List<Rec>> _proofs = {}; // payment screenshots, by rent row id
  Map<int, List<Rec>> _payments = {}; // payments, by rent row id

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final t = await AppDb.I.tenant(widget.tenantId);
    final l = await AppDb.I.ledger(widget.tenantId);
    final d = await AppDb.I.idDocs(widget.tenantId);
    final pr = await AppDb.I.proofsForTenant(widget.tenantId);
    final pay = await AppDb.I.paymentsForTenant(widget.tenantId);
    final ch = await AppDb.I.rentChanges(widget.tenantId);
    if (mounted) {
      setState(() {
        _t = t;
        _ledger = l;
        _docs = d;
        _proofs = pr;
        _payments = pay;
        _changes = ch;
      });
    }
  }

  bool get _archived => (_t!['is_archived'] as int) == 1;

  /// This month's rent as stored on its rent row (what the Income tab uses).
  int _currentRentValue(Rec t) {
    final n = DateTime.now();
    for (final e in _ledger) {
      if (e['year'] == n.year && e['month'] == n.month) {
        return e['amount_due'] as int;
      }
    }
    return rentInMonth(t, _changes, n.year, n.month);
  }

  /// Months whose stored rent differs from what this tenant's rent rules say
  /// (and were not edited by hand). This is what a wrong old rent looks like.
  List<Rec> _staleRows(Rec t) => [
        for (final e in _ledger)
          if ((e['due_overridden'] as int) == 0 &&
              (e['amount_due'] as int) !=
                  rentInMonth(t, _changes, e['year'] as int, e['month'] as int))
            e
      ];

  Future<void> _fixAllMonths() async {
    final ok = await confirm(
        context,
        'Fix the rent in all months?',
        'Every month whose amount you did not edit by hand is set to this tenant\'s rent. '
        'Payments you recorded are kept. A month that was marked received in one go at the old amount is corrected to the new amount.',
        yes: 'Fix all months');
    if (!ok) return;
    await AppDb.I.recalcDues(widget.tenantId, fixPayments: true);
    if (mounted) toast(context, 'All months now match the tenant\'s rent.');
    _load();
  }

  Future<void> _archive() async {
    if (_archived) {
      await AppDb.I.setArchived(widget.tenantId, false);
      if (mounted) toast(context, 'Tenant is active again. Rent tracking restarts this month.');
    } else {
      final ok = await confirm(
          context,
          'Archive ${_t!['name']}?',
          'They will be hidden from your active lists and no new rent rows will be added. All their rent history and photos stay saved, and any unpaid rent still shows as overdue. You can unarchive any time.',
          yes: 'Archive');
      if (!ok) return;
      await AppDb.I.setArchived(widget.tenantId, true);
    }
    _load();
  }

  Future<void> _delete() async {
    final ok = await confirm(
        context,
        'Delete ${_t!['name']} forever?',
        'This permanently deletes the tenant, all rent history and all photos. This cannot be undone. (Tip: use Archive to keep the history.)',
        yes: 'Delete');
    if (!ok) return;
    await AppDb.I.deleteTenant(widget.tenantId);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _addId() async {
    final v = await askFields(context, 'Add ID document', [
      const Field('label', 'Document name (Aadhaar, PAN, Passport…)',
          initial: 'Aadhaar', required: true),
    ]);
    if (v == null || !mounted) return;
    final paths = await pickPhotos(context, 'ids');
    if (paths.isEmpty) return;
    for (var i = 0; i < paths.length; i++) {
      // Several photos of one document (front, back...) get numbered names.
      final label = paths.length == 1 ? v['label']! : '${v['label']} ${i + 1}';
      await AppDb.I.addIdDoc(widget.tenantId, label, paths[i]);
    }
    _load();
  }

  Future<void> _addEarlierMonth(Rec t) async {
    final first = _ledger.isEmpty
        ? today()
        : DateTime(_ledger.last['year'] as int, _ledger.last['month'] as int, 1);
    final now = today();
    final d = await pickDate(
        context, DateTime(first.year, first.month - 1, 1),
        first: DateTime(2000), last: DateTime(now.year, now.month + 1, 0));
    if (d == null) return;
    final added = await AppDb.I
        .addRentMonth(t, d.year, d.month, rentInMonth(t, _changes, d.year, d.month));
    if (!mounted) return;
    toast(
        context,
        added
            ? 'Added ${monthNames[d.month - 1]} ${d.year}. Now record the payment.'
            : 'That month is already in the list.');
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = _t;
    if (t == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator()));
    }
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(t['name'] as String),
          actions: [
            PopupMenuButton<String>(
              onSelected: (s) async {
                if (s == 'edit') {
                  await go(context, TenantFormScreen(tenant: t));
                  _load();
                } else if (s == 'fix') {
                  _fixAllMonths();
                } else if (s == 'archive') {
                  _archive();
                } else {
                  _delete();
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Edit details')),
                const PopupMenuItem(
                    value: 'fix', child: Text('Recalculate rent in all months')),
                PopupMenuItem(
                    value: 'archive',
                    child: Text(_archived ? 'Unarchive' : 'Archive (tenant left)')),
                const PopupMenuItem(value: 'delete', child: Text('Delete forever')),
              ],
            ),
          ],
          bottom: const TabBar(tabs: [
            Tab(text: 'Rent'),
            Tab(text: 'ID documents'),
            Tab(text: 'Details'),
          ]),
        ),
        body: TabBarView(children: [_rentTab(t), _idTab(), _detailsTab(t)]),
      ),
    );
  }

  Widget _rentTab(Rec t) {
    final received = _ledger.fold<int>(0, (s, e) => s + (e['amount_received'] as int));
    final pending = _ledger.fold<int>(0, (s, e) {
      final left = (e['amount_due'] as int) - (e['amount_received'] as int);
      return s + (left > 0 ? left : 0);
    });
    final stale = _staleRows(t);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 40), children: [
      if (_archived)
        Card(
          color: Colors.grey.shade300,
          child: const ListTile(
              leading: Icon(Icons.archive),
              title: Text('Archived tenant'),
              subtitle: Text('History is kept. Use the menu to unarchive.')),
        ),
      if (stale.isNotEmpty)
        Card(
          color: Colors.orange.shade50,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.warning_amber, color: Colors.orange.shade800),
                const SizedBox(width: 8),
                const Expanded(
                    child: Text('Some months have a different rent',
                        style: TextStyle(fontWeight: FontWeight.bold))),
              ]),
              const SizedBox(height: 8),
              Text(
                  '${stale.length} month${stale.length == 1 ? '' : 's'} do not match this tenant\'s rent '
                  '(for example ${monthNames[(stale.first['month'] as int) - 1]} ${stale.first['year']} shows '
                  '${fmtMoney(stale.first['amount_due'] as int)}, but the rent says '
                  '${fmtMoney(rentInMonth(t, _changes, stale.first['year'] as int, stale.first['month'] as int))}). '
                  'This also changes your Income totals.'),
              const SizedBox(height: 12),
              FilledButton(onPressed: _fixAllMonths, child: const Text('Fix all months')),
            ]),
          ),
        ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${t['house_name']} · ${t['floor_label']}'),
            const SizedBox(height: 8),
            Text('Rent ${fmtMoney(_currentRentValue(t))} / month · due by day ${t['due_day']}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text('Advance held: ${fmtMoney(t['advance_amount'] as int)}'),
            if (rentIncreaseRule(t) != null)
              Text('Rent increase: ${rentIncreaseRule(t)}. ${rentIncreaseNext(t, _changes)}'),
            const SizedBox(height: 4),
            Text('Total received: ${fmtMoney(received)}   ·   Pending: ${fmtMoney(pending)}'),
          ]),
        ),
      ),
      const SizedBox(height: 14),
      OutlinedButton.icon(
          onPressed: () => _addEarlierMonth(t),
          icon: const Icon(Icons.history),
          label: const Text('Add an earlier month')),
      if (_ledger.isEmpty) emptyState('No rent rows yet.'),
      for (var i = 0; i < _ledger.length; i++)
        RentCard(
          key: ValueKey(_ledger[i]['id']),
          entry: _ledger[i],
          onChanged: _load,
          payments: _payments[_ledger[i]['id']] ?? const <Rec>[],
          proofs: _proofs[_ledger[i]['id']] ?? const <Rec>[],
          // The list is newest first, so the next item is the previous month.
          increasedFrom: i + 1 < _ledger.length &&
                  (_ledger[i + 1]['amount_due'] as int) <
                      (_ledger[i]['amount_due'] as int)
              ? _ledger[i + 1]['amount_due'] as int
              : null,
        ),
    ]);
  }

  Widget _idTab() {
    return ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 40), children: [
      FilledButton.icon(
          onPressed: _addId,
          icon: const Icon(Icons.add_a_photo),
          label: const Text('Add ID photos (you can pick many)')),
      const SizedBox(height: 16),
      if (_docs.isEmpty) emptyState('No ID documents saved.\nPhotos stay only on this phone.'),
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 14,
        crossAxisSpacing: 14,
        children: [
          for (final d in _docs)
            Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => viewPhoto(context, d['file_path'] as String,
                    title: d['label'] as String),
                child: Stack(fit: StackFit.expand, children: [
                  photoThumb(d['file_path'] as String, size: 200),
                  Positioned(
                    left: 0, right: 0, bottom: 0,
                    child: Container(
                      color: Colors.black54,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(children: [
                        Expanded(
                            child: Text(d['label'] as String,
                                style: const TextStyle(color: Colors.white))),
                        IconButton(
                          icon: const Icon(Icons.delete, color: Colors.white),
                          onPressed: () async {
                            final ok = await confirm(context, 'Delete this photo?',
                                'The ${d['label']} photo will be removed from this phone.',
                                yes: 'Delete');
                            if (!ok) return;
                            await AppDb.I.deleteIdDoc(d);
                            _load();
                          },
                        ),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
        ],
      ),
    ]);
  }

  Widget _detailsTab(Rec t) {
    Widget row(String k, String v) => ListTile(title: Text(k), subtitle: Text(v.isEmpty ? '—' : v, style: const TextStyle(fontSize: 16)));
    final le = t['lease_end_date'] as String?;
    final fee = switch (t['late_fee_type']) {
      'flat' => '${fmtMoney(t['late_fee_value'] as int)} flat',
      'per_day' => '${fmtMoney(t['late_fee_value'] as int)} per late day',
      _ => 'None',
    };
    final next = rentIncreaseNext(t, _changes);
    return ListView(children: [
      row('Phone', t['phone'] as String),
      row('House / floor', '${t['house_name']} · ${t['floor_label']}'),
      row('Move-in date', fmtDate(t['move_in_date'] as String)),
      row('Rent tracked from', fmtDate(t['rent_start_date'] as String)),
      row('Rent this month', fmtMoney(_currentRentValue(t))),
      row('Starting rent (on the tracking start date)', fmtMoney(t['monthly_rent'] as int)),
      for (final c in _changes)
        row('Rent changed from ${monthNames[c.from.month - 1]} ${c.from.year}',
            fmtMoney(c.rent)),
      row('Automatic rent increase', rentIncreaseRule(t) ?? ''),
      if (next != null) row('Next increase', next),
      row('Advance / deposit', fmtMoney(t['advance_amount'] as int)),
      row('Last day to pay', 'Day ${t['due_day']} of every month'),
      row('Late fee', '$fee · grace ${t['grace_days']} days'),
      row('Lease ends', le == null ? '' : fmtDate(le)),
      if (le != null && dayDiff(today(), parseYmd(le)) <= 60 && dayDiff(today(), parseYmd(le)) >= 0)
        const ListTile(
            leading: Icon(Icons.event_busy, color: Colors.orange),
            title: Text('Lease ends within 60 days')),
    ]);
  }
}

/// One month's rent row: what is due, every payment made, and the actions.
class RentCard extends StatelessWidget {
  final Rec entry;
  final VoidCallback onChanged;
  final int? increasedFrom;
  final List<Rec> payments; // instalments, oldest first
  final List<Rec> proofs; // payment screenshots for this month
  const RentCard(
      {super.key,
      required this.entry,
      required this.onChanged,
      this.increasedFrom,
      this.payments = const <Rec>[],
      this.proofs = const <Rec>[]});

  int get _id => entry['id'] as int;
  int get _due => entry['amount_due'] as int;
  int get _rec => entry['amount_received'] as int;
  int get _balance => _due > _rec ? _due - _rec : 0;
  String get _status => entry['status'] as String;

  /// One tap: the whole remaining balance arrived today.
  Future<void> _receivedBalance(BuildContext c) async {
    if (_balance <= 0) return;
    await AppDb.I.addPayment(_id, amount: _balance, paidOn: ymd(today()));
    onChanged();
  }

  /// The remaining balance arrived on a date you pick (for past months).
  Future<void> _receivedOnDate(BuildContext c) async {
    if (_balance <= 0) return;
    final d = await pickDate(c, today(), last: today());
    if (d == null) return;
    await AppDb.I.addPayment(_id, amount: _balance, paidOn: ymd(d));
    onChanged();
  }

  Future<void> _addPayment(BuildContext c) async {
    final r = await showPaymentDialog(c, suggested: _balance);
    if (r == null) return;
    await AppDb.I.addPayment(_id,
        amount: r['amount'] as int,
        paidOn: r['paid_on'] as String,
        method: r['method'] as String,
        reference: r['reference'] as String,
        note: r['note'] as String);
    onChanged();
  }

  Future<void> _editPayment(BuildContext c, Rec p) async {
    final r = await showPaymentDialog(c, suggested: 0, payment: p);
    if (r == null) return;
    if (r['delete'] == true) {
      if (!c.mounted) return;
      final ok = await confirm(c, 'Delete this payment?',
          '${fmtMoney(p['amount'] as int)} received on ${fmtDate(p['paid_on'] as String)} will be removed.',
          yes: 'Delete');
      if (!ok) return;
      await AppDb.I.deletePayment(p);
    } else {
      await AppDb.I.updatePayment(p, {
        'amount': r['amount'],
        'paid_on': r['paid_on'],
        'method': r['method'],
        'reference': r['reference'],
        'note': r['note'],
      });
    }
    onChanged();
  }

  Future<void> _clearPayments(BuildContext c) async {
    final ok = await confirm(c, 'Clear all payments for this month?',
        'All ${payments.length} recorded payment${payments.length == 1 ? '' : 's'} will be removed and the month will show as not received.',
        yes: 'Clear payments');
    if (!ok) return;
    await AppDb.I.clearPayments(_id);
    onChanged();
  }

  Future<void> _changeDueDate(BuildContext c) async {
    final d = await pickDate(c, parseYmd(entry['due_date'] as String));
    if (d == null) return;
    await AppDb.I.updateEntry(_id, {'due_date': ymd(d)});
    onChanged();
  }

  Future<void> _addProofs(BuildContext c) async {
    final paths = await pickPhotos(c, 'proofs');
    for (final p in paths) {
      await AppDb.I.addProof(_id, p);
    }
    if (paths.isNotEmpty) onChanged();
  }

  Future<void> _removeProof(BuildContext c, Rec p) async {
    final ok = await confirm(c, 'Delete this screenshot?',
        'It will be removed from this phone.',
        yes: 'Delete');
    if (!ok) return;
    await AppDb.I.deleteProof(p);
    onChanged();
  }

  Future<void> _changeAmount(BuildContext c) async {
    final v = await askFields(c, 'Rent amount for this month', [
      Field('amt', 'Amount due (₹)', initial: '$_due', required: true, number: true),
    ]);
    if (v == null) return;
    await AppDb.I.setAmountDue(entry, parseInt(v['amt']!)!);
    onChanged();
  }

  Future<void> _note(BuildContext c) async {
    final v = await askFields(c, 'Note', [
      Field('n', 'Note for this month', initial: entry['notes'] as String, multiline: true),
    ]);
    if (v == null) return;
    await AppDb.I.updateEntry(_id, {'notes': v['n']});
    onChanged();
  }

  Widget _thumb(BuildContext c, Rec p) => SizedBox(
        width: 76,
        height: 76,
        child: Stack(children: [
          Positioned.fill(
            child: InkWell(
              onTap: () =>
                  viewPhoto(c, p['path'] as String, title: 'Payment screenshot'),
              child: photoThumb(p['path'] as String, size: 76),
            ),
          ),
          Positioned(
            right: 3,
            top: 3,
            child: GestureDetector(
              onTap: () => _removeProof(c, p),
              child: const CircleAvatar(
                  radius: 13,
                  backgroundColor: Colors.black87,
                  child: Icon(Icons.close, size: 16, color: Colors.white)),
            ),
          ),
        ]),
      );

  Widget _paymentRow(BuildContext c, Rec p) {
    final method = kPayMethods[p['method']] ?? '';
    final ref = p['reference'] as String;
    final note = p['note'] as String;
    final detail = [
      fmtDate(p['paid_on'] as String),
      if (method.isNotEmpty) method,
      if (ref.isNotEmpty) 'Ref $ref',
      if (note.isNotEmpty) note,
    ].join(' · ');
    return InkWell(
      onTap: () => _editPayment(c, p),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.payments_outlined, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(fmtMoney(p['amount'] as int),
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(detail, style: const TextStyle(color: Colors.black54)),
            ]),
          ),
          const Icon(Icons.edit_outlined, size: 18, color: Colors.black38),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = rentState(entry);
    final notes = entry['notes'] as String;
    final dueDate = parseYmd(entry['due_date'] as String);
    final ref = _status == 'paid' && entry['payment_date'] != null
        ? parseYmd(entry['payment_date'] as String)
        : today();
    final fee = _status == 'paid' && _rec >= _due && dayDiff(dueDate, ref) <= 0
        ? 0
        : lateFee(
            type: entry['late_fee_type'] as String,
            value: entry['late_fee_value'] as int,
            graceDays: entry['grace_days'] as int,
            dueDate: dueDate,
            refDate: ref);
    return Card(
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text('${monthNames[(entry['month'] as int) - 1]} ${entry['year']}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ),
            Text(fmtMoney(_due),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          ]),
          const SizedBox(height: 4),
          InkWell(
            onTap: () => _changeDueDate(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text('Last day to pay: ${fmtDate(entry['due_date'] as String)}  ✎',
                  style: const TextStyle(color: Colors.black54)),
            ),
          ),
          if (increasedFrom != null)
            Text('Rent increased from ${fmtMoney(increasedFrom!)}',
                style: TextStyle(color: Colors.orange.shade800)),
          Text(st.text,
              style: TextStyle(color: st.color, fontSize: 16, fontWeight: FontWeight.w600)),
          if (_rec > 0)
            Text('Received ${fmtMoney(_rec)} of ${fmtMoney(_due)}'
                '${_balance > 0 ? ' · balance ${fmtMoney(_balance)}' : ''}'),
          if (_rec > _due)
            Text('Extra received: ${fmtMoney(_rec - _due)}',
                style: TextStyle(color: Colors.blueGrey.shade700)),
          if (fee > 0)
            Text('Late fee to charge: ${fmtMoney(fee)}',
                style: TextStyle(color: Colors.red.shade700)),
          if (notes.isNotEmpty) Text('Note: $notes'),
          if (payments.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('Payments (${payments.length})',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            for (final p in payments) _paymentRow(context, p),
          ],
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (_balance > 0)
              FilledButton.icon(
                  onPressed: () => _receivedBalance(context),
                  icon: const Icon(Icons.check_circle),
                  label: Text(payments.isEmpty
                      ? 'Received'
                      : 'Received balance ${fmtMoney(_balance)}')),
            OutlinedButton.icon(
                onPressed: () => _addPayment(context),
                icon: const Icon(Icons.add),
                label: const Text('Add payment')),
            OutlinedButton.icon(
                onPressed: () => _addProofs(context),
                icon: const Icon(Icons.add_a_photo),
                label: Text(proofs.isEmpty ? 'Add screenshots' : 'Add more screenshots')),
            PopupMenuButton<String>(
              tooltip: 'More',
              icon: const Icon(Icons.more_horiz),
              onSelected: (s) {
                switch (s) {
                  case 'on_date':
                    _receivedOnDate(context);
                  case 'note':
                    _note(context);
                  case 'amount':
                    _changeAmount(context);
                  case 'clear':
                    _clearPayments(context);
                }
              },
              itemBuilder: (_) => [
                if (_balance > 0)
                  const PopupMenuItem(
                      value: 'on_date', child: Text('Received in full on a date…')),
                const PopupMenuItem(value: 'note', child: Text('Note')),
                const PopupMenuItem(
                    value: 'amount', child: Text('Change rent amount for this month')),
                if (payments.isNotEmpty)
                  const PopupMenuItem(value: 'clear', child: Text('Clear all payments')),
              ],
            ),
          ]),
          if (proofs.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final p in proofs) _thumb(context, p),
            ]),
          ],
        ]),
      ),
    );
  }
}
