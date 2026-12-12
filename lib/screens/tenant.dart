import 'package:flutter/material.dart';

import '../db.dart';
import '../logic.dart';
import '../util.dart';
import 'tenant_form.dart';

int _esc(Rec t) => (t['escalation_months'] as int?) ?? 0;
double _pct(Rec t) => ((t['escalation_percent'] as num?) ?? 0).toDouble();

/// The tenant's rent in a given month, including automatic increases.
int rentInMonth(Rec t, int year, int month) => rentForMonth(
    baseRent: t['monthly_rent'] as int,
    start: parseYmd(t['rent_start_date'] as String),
    year: year,
    month: month,
    everyMonths: _esc(t),
    percent: _pct(t));

int currentRent(Rec t) {
  final n = DateTime.now();
  return rentInMonth(t, n.year, n.month);
}

/// "5% every 11 months", or null when the tenant has no automatic increase.
String? rentIncreaseRule(Rec t) {
  if (_esc(t) <= 0 || _pct(t) <= 0) return null;
  final p = _pct(t);
  final ps = p == p.roundToDouble() ? p.toStringAsFixed(0) : '$p';
  return '$ps% every ${_esc(t)} month${_esc(t) == 1 ? '' : 's'}';
}

/// "Next increase: Dec 2026 → ₹15,750", or null when there is no increase rule.
String? rentIncreaseNext(Rec t) {
  if (rentIncreaseRule(t) == null) return null;
  final next = nextIncreaseMonth(
      parseYmd(t['rent_start_date'] as String), today(), _esc(t));
  return 'Next increase: ${monthNames[next.month - 1]} ${next.year} → '
      '${fmtMoney(rentInMonth(t, next.year, next.month))}';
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
  Map<int, List<Rec>> _proofs = {}; // payment screenshots, by rent row id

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
    if (mounted) {
      setState(() {
        _t = t;
        _ledger = l;
        _docs = d;
        _proofs = pr;
      });
    }
  }

  bool get _archived => (_t!['is_archived'] as int) == 1;

  Future<void> _archive() async {
    if (_archived) {
      await AppDb.I.setArchived(widget.tenantId, false);
      if (mounted) toast(context, 'Tenant is active again. Rent tracking restarts this month.');
    } else {
      final ok = await confirm(
          context,
          'Archive ${_t!['name']}?',
          'They will be hidden from your active lists and no new rent rows will be added. All their rent history and photos stay saved. You can unarchive any time.',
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
        .addRentMonth(t, d.year, d.month, rentInMonth(t, d.year, d.month));
    if (!mounted) return;
    toast(
        context,
        added
            ? 'Added ${monthNames[d.month - 1]} ${d.year}. Now mark it received.'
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
                } else if (s == 'archive') {
                  _archive();
                } else {
                  _delete();
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Edit details')),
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
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 40), children: [
      if (_archived)
        Card(
          color: Colors.grey.shade300,
          child: const ListTile(
              leading: Icon(Icons.archive),
              title: Text('Archived tenant'),
              subtitle: Text('History is kept. Use the menu to unarchive.')),
        ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${t['house_name']} · ${t['floor_label']}'),
            const SizedBox(height: 6),
            Text('Rent ${fmtMoney(currentRent(t))} / month · due by day ${t['due_day']}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text('Advance held: ${fmtMoney(t['advance_amount'] as int)}'),
            if (rentIncreaseRule(t) != null)
              Text('Rent increase: ${rentIncreaseRule(t)}. ${rentIncreaseNext(t)}'),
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
    return ListView(children: [
      row('Phone', t['phone'] as String),
      row('House / floor', '${t['house_name']} · ${t['floor_label']}'),
      row('Move-in date', fmtDate(t['move_in_date'] as String)),
      row('Rent tracked from', fmtDate(t['rent_start_date'] as String)),
      row('Rent this month', fmtMoney(currentRent(t))),
      row('Starting rent (on the tracking start date)', fmtMoney(t['monthly_rent'] as int)),
      row('Automatic rent increase', rentIncreaseRule(t) ?? ''),
      if (rentIncreaseNext(t) != null) row('Next increase', rentIncreaseNext(t)!),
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

/// One month's rent row with all its actions.
class RentCard extends StatelessWidget {
  final Rec entry;
  final VoidCallback onChanged;
  final int? increasedFrom;
  final List<Rec> proofs; // payment screenshots for this month
  const RentCard(
      {super.key,
      required this.entry,
      required this.onChanged,
      this.increasedFrom,
      this.proofs = const <Rec>[]});

  int get _due => entry['amount_due'] as int;
  int get _rec => entry['amount_received'] as int;
  String get _status => entry['status'] as String;

  Future<void> _received(BuildContext c) async {
    await AppDb.I.setReceived(entry, _due); // stores today's date automatically
    onChanged();
  }

  Future<void> _partial(BuildContext c) async {
    final v = await askFields(c, 'Total received so far', [
      Field('amt', 'Amount received (₹)',
          initial: _rec > 0 ? '$_rec' : '', required: true, number: true),
    ]);
    if (v == null) return;
    await AppDb.I.setReceived(entry, parseInt(v['amt']!)!);
    onChanged();
  }

  Future<void> _undo(BuildContext c) async {
    final ok = await confirm(c, 'Mark as not received?',
        'The payment amount and date for this month will be cleared.',
        yes: 'Yes, clear it');
    if (!ok) return;
    await AppDb.I.setReceived(entry, 0);
    onChanged();
  }

  Future<void> _changePaidDate(BuildContext c) async {
    final cur = entry['payment_date'] as String?;
    final d = await pickDate(c, cur == null ? today() : parseYmd(cur),
        last: today());
    if (d == null) return;
    await AppDb.I.updateEntry(entry['id'] as int, {'payment_date': ymd(d)});
    onChanged();
  }

  Future<void> _changeDueDate(BuildContext c) async {
    final d = await pickDate(c, parseYmd(entry['due_date'] as String));
    if (d == null) return;
    await AppDb.I.updateEntry(entry['id'] as int, {'due_date': ymd(d)});
    onChanged();
  }

  Future<void> _addProofs(BuildContext c) async {
    final paths = await pickPhotos(c, 'proofs');
    for (final p in paths) {
      await AppDb.I.addProof(entry['id'] as int, p);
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

  /// Marks the month as fully paid on a date you choose (for past months).
  Future<void> _receivedOn(BuildContext c) async {
    final d = await pickDate(c, today(), last: today());
    if (d == null) return;
    await AppDb.I.setReceived(entry, _due, paymentDate: ymd(d));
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

  Future<void> _note(BuildContext c) async {
    final v = await askFields(c, 'Note', [
      Field('n', 'Note for this month', initial: entry['notes'] as String, multiline: true),
    ]);
    if (v == null) return;
    await AppDb.I.updateEntry(entry['id'] as int, {'notes': v['n']});
    onChanged();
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
            Text('Received ${fmtMoney(_rec)}'
                '${_status == 'partial' ? ' · balance ${fmtMoney(_due - _rec)}' : ''}'),
          if (fee > 0)
            Text('Late fee to charge: ${fmtMoney(fee)}',
                style: TextStyle(color: Colors.red.shade700)),
          if (notes.isNotEmpty) Text('Note: $notes'),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (_status != 'paid')
              FilledButton.icon(
                  onPressed: () => _received(context),
                  icon: const Icon(Icons.check_circle),
                  label: const Text('Received')),
            if (_status != 'paid')
              OutlinedButton(
                  onPressed: () => _receivedOn(context),
                  child: const Text('Received on a date')),
            if (_status != 'paid')
              OutlinedButton(
                  onPressed: () => _partial(context), child: const Text('Part payment')),
            if (_status != 'unpaid')
              OutlinedButton(
                  onPressed: () => _changePaidDate(context),
                  child: const Text('Change paid date')),
            if (_status != 'unpaid')
              OutlinedButton(
                  onPressed: () => _undo(context), child: const Text('Not received')),
            OutlinedButton.icon(
                onPressed: () => _addProofs(context),
                icon: const Icon(Icons.add_a_photo),
                label: Text(proofs.isEmpty ? 'Add screenshots' : 'Add more screenshots')),
            OutlinedButton.icon(
                onPressed: () => _note(context),
                icon: const Icon(Icons.edit_note),
                label: const Text('Note')),
            OutlinedButton(
                onPressed: () => _changeAmount(context),
                child: const Text('Change amount')),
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
