import 'package:flutter/material.dart';

import '../db.dart';
import '../util.dart';
import '../theme.dart';
import 'reports.dart';
import 'settings.dart';
import 'structure.dart';
import 'tenant.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      const DashboardTab(),
      const HousesTab(),
      const TenantsTab(),
      const ReportsTab(),
    ];
    const titles = ['Home', 'My Houses', 'Tenants', 'Income'];
    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_tab]),
        actions: [
          IconButton(
            tooltip: 'Settings, backup and lock',
            icon: const Icon(Icons.settings),
            onPressed: () => go(context, const SettingsScreen()),
          ),
        ],
      ),
      extendBody: true, // content scrolls under the translucent tab bar
      body: pages[_tab],
      bottomNavigationBar: GlassBar(
        child: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Home'),
            NavigationDestination(icon: Icon(Icons.home_work_outlined), selectedIcon: Icon(Icons.home_work), label: 'Houses'),
            NavigationDestination(icon: Icon(Icons.people_outline), selectedIcon: Icon(Icons.people), label: 'Tenants'),
            NavigationDestination(icon: Icon(Icons.bar_chart_outlined), selectedIcon: Icon(Icons.bar_chart), label: 'Income'),
          ],
        ),
      ),
    );
  }
}

class DashboardTab extends StatefulWidget {
  const DashboardTab({super.key});
  @override
  State<DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends State<DashboardTab> {
  Rec? _d;
  List<Rec> _overdue = [];
  List<Rec> _soon = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = await AppDb.I.dashboard();
    final o = await AppDb.I.overdueEntries();
    final s = await AppDb.I.dueSoon(3);
    if (mounted) {
      setState(() {
        _d = d;
        _overdue = o;
        _soon = s;
      });
    }
  }

  Widget _stat(String label, String value, IconData icon, {Color? color}) =>
      Expanded(
        child: Card(
          margin: const EdgeInsets.all(6),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: color),
              const SizedBox(height: 8),
              Text(value,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              Text(label),
            ]),
          ),
        ),
      );

  Widget _entryTile(Rec e) {
    final st = rentState(e);
    final left = (e['amount_due'] as int) - (e['amount_received'] as int);
    return ListTile(
      title: Text('${e['tenant_name']} · ${fmtMoney(left)}'),
      subtitle: Text('${e['house_name']} · ${e['floor_label']}\n'
          '${monthNames[(e['month'] as int) - 1]} ${e['year']}'
          '${e['archived'] == 1 ? ' · archived tenant' : ''}'),
      isThreeLine: true,
      trailing: Text(st.text,
          style: TextStyle(color: st.color, fontWeight: FontWeight.w600)),
      onTap: () async {
        await go(context, TenantScreen(tenantId: e['tid'] as int));
        _load();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    if (d == null) return const Center(child: CircularProgressIndicator());
    final due = d['due'] as int, col = d['collected'] as int;
    final pct = due == 0 ? 0 : (col * 100 / due).round();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 120), children: [
        Row(children: [
          _stat('Houses', '${d['houses']}', Icons.home_work),
          _stat('Tenants', '${d['tenants']}', Icons.people),
        ]),
        Row(children: [
          _stat('Collected this month', '$pct%', Icons.pie_chart,
              color: Colors.green),
          _stat('Tenants overdue','${d['overdue_count']}', Icons.warning_amber,
              color: Colors.red),
        ]),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
              'This month: ${fmtMoney(col)} received of ${fmtMoney(due)} due',
              style: const TextStyle(fontSize: 16)),
        ),
        if (_overdue.isNotEmpty) ...[
          const Padding(
              padding: EdgeInsets.fromLTRB(8, 12, 8, 0),
              child: Text('Overdue – follow up',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
          for (final e in _overdue) _entryTile(e),
        ],
        if (_soon.isNotEmpty) ...[
          const Padding(
              padding: EdgeInsets.fromLTRB(8, 12, 8, 0),
              child: Text('Due in the next 3 days',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
          for (final e in _soon) _entryTile(e),
        ],
        if (_overdue.isEmpty && _soon.isEmpty && (d['tenants'] as int) > 0)
          const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Nothing overdue. All good! 🎉',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 16))),
        if ((d['houses'] as int) == 0)
          emptyState('Welcome! Open the "Houses" tab and add your first house.'),
      ]),
    );
  }
}

class TenantsTab extends StatefulWidget {
  const TenantsTab({super.key});
  @override
  State<TenantsTab> createState() => _TenantsTabState();
}

class _TenantsTabState extends State<TenantsTab> {
  String _filter = 'all'; // all | unpaid | paid | archived
  String _q = '';
  List<Rec> _rows = [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var rows = await AppDb.I.tenants(archived: _filter == 'archived', q: _q);
    if (_filter == 'paid') {
      rows = rows.where((r) => r['cur_status'] == 'paid').toList();
    } else if (_filter == 'unpaid') {
      rows = rows
          .where((r) => r['cur_status'] == 'unpaid' || r['cur_status'] == 'partial')
          .toList();
    }
    if (mounted) {
      setState(() {
        _rows = rows;
        _loaded = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: TextField(
          decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search name, phone or house',
              border: OutlineInputBorder()),
          onChanged: (v) {
            _q = v;
            _load();
          },
        ),
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          for (final f in const {
            'all': 'All',
            'unpaid': 'Not paid this month',
            'paid': 'Paid this month',
            'archived': 'Archived'
          }.entries)
            Padding(
              padding: const EdgeInsets.all(4),
              child: ChoiceChip(
                label: Text(f.value),
                selected: _filter == f.key,
                onSelected: (_) {
                  _filter = f.key;
                  _load();
                },
              ),
            ),
        ]),
      ),
      Expanded(
        child: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : _rows.isEmpty
                ? emptyState(_filter == 'archived'
                    ? 'No archived tenants.'
                    : 'No tenants found.\nAdd tenants from a house → floor.')
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 110),
                    itemCount: _rows.length,
                    itemBuilder: (_, i) {
                      final t = _rows[i];
                      return ListTile(
                        leading: CircleAvatar(
                            child: Text((t['name'] as String)[0].toUpperCase())),
                        title: Text(t['name'] as String),
                        subtitle: Text('${t['house_name']} · ${t['floor_label']}'),
                        trailing: _filter == 'archived'
                            ? const Icon(Icons.archive)
                            : _statusChip(t['cur_status'] as String?),
                        onTap: () async {
                          await go(context, TenantScreen(tenantId: t['id'] as int));
                          _load();
                        },
                      );
                    },
                  ),
      ),
    ]);
  }
}

Widget _statusChip(String? s) {
  final (text, color) = switch (s) {
    'paid' => ('Paid', Colors.green),
    'partial' => ('Part paid', Colors.orange),
    'unpaid' => ('Not paid', Colors.red),
    _ => ('—', Colors.grey),
  };
  return Chip(
      label: Text(text, style: const TextStyle(color: Colors.white)),
      backgroundColor: color);
}
