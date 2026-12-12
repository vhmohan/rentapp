import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../db.dart';
import '../util.dart';
import 'expenses.dart';
import 'tenant.dart';
import 'tenant_form.dart';

/// Tab: list of houses.
class HousesTab extends StatefulWidget {
  const HousesTab({super.key});
  @override
  State<HousesTab> createState() => _HousesTabState();
}

class _HousesTabState extends State<HousesTab> {
  List<Rec>? _rows;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await AppDb.I.houses();
    if (mounted) setState(() => _rows = r);
  }

  Future<void> _edit([Rec? h]) async {
    final v = await askFields(context, h == null ? 'Add house' : 'Edit house', [
      Field('name', 'House name (e.g. Green Villa)',
          initial: (h?['name'] as String?) ?? '', required: true),
      Field('address', 'Address',
          initial: (h?['address'] as String?) ?? '', multiline: true),
    ]);
    if (v == null) return;
    await AppDb.I.saveHouse(h?['id'] as int?, v['name']!, v['address']!);
    _load();
  }

  Future<void> _delete(Rec h) async {
    final ok = await confirm(
        context,
        'Delete "${h['name']}"?',
        'This permanently deletes the house, all its floors, tenants, rent history and photos. This cannot be undone.',
        yes: 'Delete');
    if (!ok) return;
    await AppDb.I.deleteHouse(h['id'] as int);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    // A Stack (not a nested Scaffold) so the button sits above the translucent tab bar.
    return Stack(fit: StackFit.expand, children: [
      rows == null
          ? const Center(child: CircularProgressIndicator())
          : rows.isEmpty
              ? emptyState('No houses yet.\nTap "Add house" to begin.')
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 190),
                  itemCount: rows.length,
                  itemBuilder: (_, i) {
                    final h = rows[i];
                    return Card(
                      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: ListTile(
                        leading: const Icon(Icons.home, size: 32),
                        title: Text(h['name'] as String,
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w600)),
                        subtitle: Text(
                            '${(h['address'] as String).isEmpty ? '' : '${h['address']}\n'}'
                            '${h['floor_count']} floors · ${h['tenant_count']} tenants'),
                        isThreeLine: (h['address'] as String).isNotEmpty,
                        trailing: PopupMenuButton<String>(
                          onSelected: (s) => s == 'edit' ? _edit(h) : _delete(h),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'edit', child: Text('Edit')),
                            PopupMenuItem(value: 'delete', child: Text('Delete')),
                          ],
                        ),
                        onTap: () async {
                          await go(context, FloorsScreen(house: h));
                          _load();
                        },
                      ),
                    );
                  },
                ),
      Positioned(
        right: 16,
        // Clear of the tab bar (about 80 tall) plus the phone's bottom safe area.
        bottom: math.max(MediaQuery.paddingOf(context).bottom + 16,
            MediaQuery.viewPaddingOf(context).bottom + 96),
        child: FloatingActionButton.extended(
          heroTag: null,
          onPressed: _edit,
          icon: const Icon(Icons.add),
          label: const Text('Add house'),
        ),
      ),
    ]);
  }
}

/// A house's floors.
class FloorsScreen extends StatefulWidget {
  final Rec house;
  const FloorsScreen({super.key, required this.house});
  @override
  State<FloorsScreen> createState() => _FloorsScreenState();
}

class _FloorsScreenState extends State<FloorsScreen> {
  List<Rec>? _rows;
  int get _hid => widget.house['id'] as int;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await AppDb.I.floors(_hid);
    if (mounted) setState(() => _rows = r);
  }

  Future<void> _edit([Rec? f]) async {
    final v = await askFields(context, f == null ? 'Add floor' : 'Rename floor', [
      Field('label', 'Floor name (e.g. Ground Floor)',
          initial: (f?['label'] as String?) ?? '', required: true),
    ]);
    if (v == null) return;
    await AppDb.I.saveFloor(f?['id'] as int?, _hid, v['label']!);
    _load();
  }

  Future<void> _delete(Rec f) async {
    final ok = await confirm(
        context,
        'Delete "${f['label']}"?',
        'This permanently deletes the floor, its tenants, rent history and photos. This cannot be undone.',
        yes: 'Delete');
    if (!ok) return;
    await AppDb.I.deleteFloor(f['id'] as int);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.house['name'] as String),
        actions: [
          IconButton(
            tooltip: 'Expenses (repairs, tax…)',
            icon: const Icon(Icons.receipt_long),
            onPressed: () => go(context, ExpensesScreen(house: widget.house)),
          ),
        ],
      ),
      body: rows == null
          ? const Center(child: CircularProgressIndicator())
          : rows.isEmpty
              ? emptyState('No floors yet.\nTap "Add floor".')
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 90),
                  itemCount: rows.length,
                  itemBuilder: (_, i) {
                    final f = rows[i];
                    final names = f['tenant_names'] as String?;
                    return Card(
                      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: ListTile(
                        leading: const Icon(Icons.layers, size: 30),
                        title: Text(f['label'] as String,
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w600)),
                        subtitle: Text(names == null ? 'Vacant' : names),
                        trailing: PopupMenuButton<String>(
                          onSelected: (s) => s == 'edit' ? _edit(f) : _delete(f),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'edit', child: Text('Rename')),
                            PopupMenuItem(value: 'delete', child: Text('Delete')),
                          ],
                        ),
                        onTap: () async {
                          await go(context, FloorScreen(floor: f, house: widget.house));
                          _load();
                        },
                      ),
                    );
                  },
                ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _edit,
        icon: const Icon(Icons.add),
        label: const Text('Add floor'),
      ),
    );
  }
}

/// One floor: its tenants (tap one to see rent months).
class FloorScreen extends StatefulWidget {
  final Rec floor, house;
  const FloorScreen({super.key, required this.floor, required this.house});
  @override
  State<FloorScreen> createState() => _FloorScreenState();
}

class _FloorScreenState extends State<FloorScreen> {
  List<Rec> _active = [], _archived = [];
  bool _loaded = false, _showArchived = false;
  int get _fid => widget.floor['id'] as int;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final a = await AppDb.I.tenants(floorId: _fid);
    final b = await AppDb.I.tenants(floorId: _fid, archived: true);
    if (mounted) {
      setState(() {
        _active = a;
        _archived = b;
        _loaded = true;
      });
    }
  }

  Widget _tile(Rec t, {bool archived = false}) {
    final s = t['cur_status'] as String?;
    final (text, color) = archived
        ? ('Archived', Colors.grey)
        : switch (s) {
            'paid' => ('Paid this month', Colors.green),
            'partial' => ('Part paid', Colors.orange),
            'unpaid' => ('Not paid yet', Colors.red),
            _ => ('', Colors.grey),
          };
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: ListTile(
        leading: CircleAvatar(child: Text((t['name'] as String)[0].toUpperCase())),
        title: Text(t['name'] as String,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        subtitle: Text('Rent ${fmtMoney(currentRent(t))} · due by day ${t['due_day']}'),
        trailing: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.bold)),
        onTap: () async {
          await go(context, TenantScreen(tenantId: t['id'] as int));
          _load();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.house['name']} · ${widget.floor['label']}'),
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.only(bottom: 90), children: [
              if (_active.isEmpty)
                emptyState('This floor is vacant.\nTap "Add tenant".'),
              for (final t in _active) _tile(t),
              if (_archived.isNotEmpty)
                SwitchListTile(
                  title: Text('Show archived tenants (${_archived.length})'),
                  value: _showArchived,
                  onChanged: (v) => setState(() => _showArchived = v),
                ),
              if (_showArchived)
                for (final t in _archived) _tile(t, archived: true),
            ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await go(context, TenantFormScreen(floorId: _fid));
          _load();
        },
        icon: const Icon(Icons.person_add),
        label: const Text('Add tenant'),
      ),
    );
  }
}
