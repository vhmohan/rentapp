import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../db.dart';
import '../util.dart';

/// Income by floor, by house and overall for a month or a whole year.
class ReportsTab extends StatefulWidget {
  const ReportsTab({super.key});
  @override
  State<ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends State<ReportsTab> {
  int _year = DateTime.now().year;
  int? _month = DateTime.now().month; // null = whole year
  List<Rec> _floors = [];
  Map<int, int> _exp = {};
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final f = await AppDb.I.floorIncome(_year, _month);
    final e = await AppDb.I.expensesByHouse(_year, _month);
    if (mounted) {
      setState(() {
        _floors = f;
        _exp = e;
        _loaded = true;
      });
    }
  }

  int _sum(Iterable<Rec> rows, String k) =>
      rows.fold<int>(0, (s, r) => s + (r[k] as int));

  Future<void> _export() async {
    String esc(Object? v) {
      final s = '$v';
      return s.contains(',') || s.contains('"') || s.contains('\n')
          ? '"${s.replaceAll('"', '""')}"'
          : s;
    }

    final period = _month == null ? '$_year' : '${monthNames[_month! - 1]} $_year';
    final b = StringBuffer('Period,House,Floor,Rent due,Collected,Pending,Overdue\n');
    for (final f in _floors) {
      b.writeln([
        period, f['house_name'], f['floor_label'], f['due'], f['collected'],
        f['pending'], f['overdue']
      ].map(esc).join(','));
    }
    final tmp = await getTemporaryDirectory();
    final file = File(p.join(tmp.path,
        'income_${_year}${_month == null ? '' : '_${_month.toString().padLeft(2, '0')}'}.csv'));
    await file.writeAsString(b.toString());
    await Share.shareXFiles([XFile(file.path)], subject: 'Rent income $period');
  }

  Widget _numRow(String label, int v, {Color? color, bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(label)),
          Text(fmtMoney(v),
              style: TextStyle(
                  color: color,
                  fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
        ]),
      );

  Widget _block(List<Rec> rows, {int expenses = 0}) => Column(children: [
        _numRow('Rent due', _sum(rows, 'due')),
        _numRow('Collected', _sum(rows, 'collected'),
            color: Colors.green.shade700, bold: true),
        _numRow('Pending', _sum(rows, 'pending'), color: Colors.orange.shade800),
        _numRow('  of which overdue', _sum(rows, 'overdue'),
            color: Colors.red.shade700),
        if (expenses > 0) ...[
          _numRow('Expenses', expenses),
          _numRow('Net income', _sum(rows, 'collected') - expenses, bold: true),
        ],
      ]);

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    final byHouse = <int, List<Rec>>{};
    for (final f in _floors) {
      byHouse.putIfAbsent(f['house_id'] as int, () => []).add(f);
    }
    final totalExp = _exp.values.fold<int>(0, (s, v) => s + v);
    final now = DateTime.now().year;
    return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 110), children: [
      Row(children: [
        Expanded(
          child: DropdownButtonFormField<int?>(
            value: _month,
            decoration: const InputDecoration(labelText: 'Month'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Whole year')),
              for (var m = 1; m <= 12; m++)
                DropdownMenuItem(value: m, child: Text(monthNames[m - 1])),
            ],
            onChanged: (v) {
              _month = v;
              _load();
            },
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: DropdownButtonFormField<int>(
            value: _year,
            decoration: const InputDecoration(labelText: 'Year'),
            items: [
              for (var y = now - 8; y <= now + 1; y++)
                DropdownMenuItem(value: y, child: Text('$y')),
            ],
            onChanged: (v) {
              _year = v!;
              _load();
            },
          ),
        ),
      ]),
      const SizedBox(height: 12),
      Card(
        color: Theme.of(context).colorScheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('All houses',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            _block(_floors, expenses: totalExp),
          ]),
        ),
      ),
      if (_floors.isEmpty) emptyState('Add houses and tenants to see income here.'),
      for (final entry in byHouse.entries)
        Card(
          child: ExpansionTile(
            initiallyExpanded: true,
            title: Text(entry.value.first['house_name'] as String,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
            subtitle: Text('Collected ${fmtMoney(_sum(entry.value, 'collected'))}'),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            children: [
              _block(entry.value, expenses: _exp[entry.key] ?? 0),
              const Divider(),
              for (final f in entry.value)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(f['floor_label'] as String,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    _block([f]),
                  ]),
                ),
            ],
          ),
        ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
          onPressed: _floors.isEmpty ? null : _export,
          icon: const Icon(Icons.ios_share),
          label: const Text('Share as Excel file (CSV) for accountant')),
      const SizedBox(height: 24),
    ]);
  }
}
