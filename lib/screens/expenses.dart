import 'package:flutter/material.dart';

import '../db.dart';
import '../util.dart';

/// Repairs, taxes, maintenance for one house.
class ExpensesScreen extends StatefulWidget {
  final Rec house;
  const ExpensesScreen({super.key, required this.house});
  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  List<Rec>? _rows;
  int get _hid => widget.house['id'] as int;
  static const cats = ['Repair', 'Maintenance', 'Property tax', 'Electricity/Water', 'Other'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await AppDb.I.expenses(_hid);
    if (mounted) setState(() => _rows = r);
  }

  Future<void> _add() async {
    final amount = TextEditingController();
    final note = TextEditingController();
    var cat = cats.first;
    var date = today();
    String? receipt;
    final form = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dc) => StatefulBuilder(
        builder: (dc, setS) => AlertDialog(
          title: const Text('Add expense'),
          content: Form(
            key: form,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                DropdownButtonFormField<String>(
                  value: cat,
                  decoration: const InputDecoration(labelText: 'Type'),
                  items: [for (final c in cats) DropdownMenuItem(value: c, child: Text(c))],
                  onChanged: (v) => setS(() => cat = v!),
                ),
                TextFormField(
                  controller: amount,
                  decoration: const InputDecoration(labelText: 'Amount (₹)'),
                  keyboardType: TextInputType.number,
                  validator: (v) => parseInt(v ?? '') == null ? 'Enter an amount' : null,
                ),
                TextFormField(
                    controller: note,
                    decoration: const InputDecoration(labelText: 'Note (optional)')),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('Date: ${fmtDate(ymd(date))}'),
                  trailing: const Icon(Icons.calendar_today),
                  onTap: () async {
                    final d = await pickDate(dc, date);
                    if (d != null) setS(() => date = d);
                  },
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final p = await pickPhoto(dc, 'receipts');
                    if (p != null) setS(() => receipt = p);
                  },
                  icon: const Icon(Icons.add_a_photo),
                  label: Text(receipt == null ? 'Add receipt photo' : 'Receipt added ✓'),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () {
                  AppDb.I.deletePhoto(receipt);
                  Navigator.pop(dc, false);
                },
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () {
                  if (form.currentState!.validate()) Navigator.pop(dc, true);
                },
                child: const Text('Save')),
          ],
        ),
      ),
    );
    if (saved != true) return;
    await AppDb.I.addExpense({
      'house_id': _hid,
      'date': ymd(date),
      'category': cat,
      'amount': parseInt(amount.text)!,
      'note': note.text.trim(),
      'receipt_path': receipt,
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final total = rows?.fold<int>(0, (s, e) => s + (e['amount'] as int)) ?? 0;
    return Scaffold(
      appBar: AppBar(title: Text('Expenses · ${widget.house['name']}')),
      body: rows == null
          ? const Center(child: CircularProgressIndicator())
          : rows.isEmpty
              ? emptyState('No expenses yet.\nAdd repairs, tax or maintenance to see your real profit.')
              : ListView(padding: const EdgeInsets.only(bottom: 90), children: [
                  ListTile(
                      title: Text('Total spent: ${fmtMoney(total)}',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
                  for (final e in rows)
                    ListTile(
                      leading: (e['receipt_path'] as String?) == null
                          ? const Icon(Icons.receipt)
                          : InkWell(
                              onTap: () => viewPhoto(context, e['receipt_path'] as String),
                              child: photoThumb(e['receipt_path'] as String, size: 44)),
                      title: Text('${e['category']} · ${fmtMoney(e['amount'] as int)}'),
                      subtitle: Text(
                          '${fmtDate(e['date'] as String)}${(e['note'] as String).isEmpty ? '' : ' · ${e['note']}'}'),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete),
                        onPressed: () async {
                          final ok = await confirm(context, 'Delete this expense?',
                              'This cannot be undone.',
                              yes: 'Delete');
                          if (!ok) return;
                          await AppDb.I.deleteExpense(e);
                          _load();
                        },
                      ),
                    ),
                ]),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add expense')),
    );
  }
}
