import 'dart:io';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'logic.dart';

typedef Rec = Map<String, Object?>;

String ymd(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
DateTime today() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

/// Local SQLite database. Everything lives on the phone. Photos are files in
/// the app's private folder; the database stores only their relative path.
class AppDb {
  AppDb._();
  static final AppDb I = AppDb._();

  static const dbName = 'rent_tracker.db';
  late String docsPath;
  Database? _db;
  Database get db => _db!;

  Future<void> init() async {
    docsPath = (await getApplicationDocumentsDirectory()).path;
    await _open();
  }

  Future<void> _open() async {
    _db = await openDatabase(
      p.join(docsPath, dbName),
      version: 4,
      onConfigure: (d) async => d.execute('PRAGMA foreign_keys = ON'),
      onCreate: _create,
      onUpgrade: (d, from, to) async {
        if (from < 2) {
          await d.execute(
              'ALTER TABLE tenants ADD COLUMN escalation_months INTEGER NOT NULL DEFAULT 0');
          await d.execute(
              'ALTER TABLE tenants ADD COLUMN escalation_percent REAL NOT NULL DEFAULT 0');
        }
        if (from < 3) {
          // Several payment screenshots per month; keep the old single one.
          await _createProofs(d);
          await d.execute(
              'INSERT INTO payment_proofs(entry_id, path) SELECT id, proof_path FROM rent_entries WHERE proof_path IS NOT NULL');
        }
        if (from < 4) {
          await d.execute('ALTER TABLE tenants ADD COLUMN resumed_on TEXT');
          await d.execute(
              'ALTER TABLE rent_entries ADD COLUMN due_overridden INTEGER NOT NULL DEFAULT 0');
          await _createMoneyTables(d);
          // Every month that already had money recorded becomes one payment.
          await d.execute('''INSERT INTO payments(entry_id, amount, paid_on)
            SELECT id, amount_received, COALESCE(payment_date, due_date)
            FROM rent_entries WHERE amount_received > 0''');
        }
      },
    );
  }

  /// Individual payments (a month can be paid in several instalments) and
  /// real rent changes (e.g. a renewal at a new rent).
  Future<void> _createMoneyTables(Database d) async {
    await d.execute('''CREATE TABLE IF NOT EXISTS payments(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      entry_id INTEGER NOT NULL REFERENCES rent_entries(id) ON DELETE CASCADE,
      amount INTEGER NOT NULL,
      paid_on TEXT NOT NULL,
      method TEXT NOT NULL DEFAULT '',
      reference TEXT NOT NULL DEFAULT '',
      note TEXT NOT NULL DEFAULT '')''');
    await d.execute('''CREATE TABLE IF NOT EXISTS rent_changes(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      tenant_id INTEGER NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
      effective_from TEXT NOT NULL,
      rent INTEGER NOT NULL)''');
  }

  Future<void> _createProofs(Database d) async {
    await d.execute('''CREATE TABLE IF NOT EXISTS payment_proofs(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      entry_id INTEGER NOT NULL REFERENCES rent_entries(id) ON DELETE CASCADE,
      path TEXT NOT NULL)''');
  }

  Future<void> _create(Database d, int v) async {
    await d.execute('''CREATE TABLE houses(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL, address TEXT NOT NULL DEFAULT '')''');
    await d.execute('''CREATE TABLE floors(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      house_id INTEGER NOT NULL REFERENCES houses(id) ON DELETE CASCADE,
      label TEXT NOT NULL)''');
    await d.execute('''CREATE TABLE tenants(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      floor_id INTEGER NOT NULL REFERENCES floors(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      phone TEXT NOT NULL DEFAULT '',
      move_in_date TEXT NOT NULL,
      rent_start_date TEXT NOT NULL,
      monthly_rent INTEGER NOT NULL,
      advance_amount INTEGER NOT NULL DEFAULT 0,
      due_day INTEGER NOT NULL DEFAULT 5,
      late_fee_type TEXT NOT NULL DEFAULT 'none',
      late_fee_value INTEGER NOT NULL DEFAULT 0,
      grace_days INTEGER NOT NULL DEFAULT 0,
      escalation_months INTEGER NOT NULL DEFAULT 0,
      escalation_percent REAL NOT NULL DEFAULT 0,
      lease_end_date TEXT,
      is_archived INTEGER NOT NULL DEFAULT 0,
      archived_on TEXT,
      resumed_on TEXT)''');
    await d.execute('''CREATE TABLE id_documents(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      tenant_id INTEGER NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
      label TEXT NOT NULL, file_path TEXT NOT NULL)''');
    await d.execute('''CREATE TABLE rent_entries(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      tenant_id INTEGER NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
      year INTEGER NOT NULL, month INTEGER NOT NULL,
      amount_due INTEGER NOT NULL,
      due_date TEXT NOT NULL,
      amount_received INTEGER NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'unpaid',
      payment_date TEXT,
      proof_path TEXT,
      notes TEXT NOT NULL DEFAULT '',
      due_overridden INTEGER NOT NULL DEFAULT 0,
      UNIQUE(tenant_id, year, month))''');
    await _createProofs(d);
    await _createMoneyTables(d);
    await d.execute('''CREATE TABLE expenses(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      house_id INTEGER NOT NULL REFERENCES houses(id) ON DELETE CASCADE,
      date TEXT NOT NULL, category TEXT NOT NULL,
      amount INTEGER NOT NULL, note TEXT NOT NULL DEFAULT '',
      receipt_path TEXT)''');
    // Reserved for a future Manager role: key 'role' = 'owner'.
    await d.execute('''CREATE TABLE app_settings(
      key TEXT PRIMARY KEY, value TEXT NOT NULL)''');
    await d.insert('app_settings', {'key': 'role', 'value': 'owner'});
  }

  // ---------- photos ----------
  File fileOf(String rel) => File(p.join(docsPath, rel));

  Future<void> _deleteFiles(Iterable<Object?> rels) async {
    for (final r in rels) {
      if (r == null) continue;
      try {
        final f = fileOf(r as String);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  Future<void> deletePhoto(String? rel) => _deleteFiles([rel]);

  // ---------- houses ----------
  Future<List<Rec>> houses() => db.rawQuery('''
    SELECT h.*,
      (SELECT COUNT(*) FROM floors f WHERE f.house_id=h.id) AS floor_count,
      (SELECT COUNT(*) FROM tenants t JOIN floors f ON f.id=t.floor_id
        WHERE f.house_id=h.id AND t.is_archived=0) AS tenant_count
    FROM houses h ORDER BY h.name COLLATE NOCASE''');

  Future<void> saveHouse(int? id, String name, String address) async {
    final v = {'name': name, 'address': address};
    if (id == null) {
      await db.insert('houses', v);
    } else {
      await db.update('houses', v, where: 'id=?', whereArgs: [id]);
    }
  }

  Future<void> deleteHouse(int id) async {
    final floors = await db.query('floors', where: 'house_id=?', whereArgs: [id]);
    for (final f in floors) {
      await deleteFloor(f['id'] as int);
    }
    final ex = await db.query('expenses',
        columns: ['receipt_path'], where: 'house_id=?', whereArgs: [id]);
    await db.delete('houses', where: 'id=?', whereArgs: [id]);
    await _deleteFiles(ex.map((e) => e['receipt_path']));
  }

  // ---------- floors ----------
  Future<List<Rec>> floors(int houseId) => db.rawQuery('''
    SELECT f.*,
      (SELECT group_concat(t.name, ', ') FROM tenants t
        WHERE t.floor_id=f.id AND t.is_archived=0) AS tenant_names
    FROM floors f WHERE f.house_id=? ORDER BY f.id''', [houseId]);

  Future<void> saveFloor(int? id, int houseId, String label) async {
    if (id == null) {
      await db.insert('floors', {'house_id': houseId, 'label': label});
    } else {
      await db.update('floors', {'label': label}, where: 'id=?', whereArgs: [id]);
    }
  }

  Future<void> deleteFloor(int id) async {
    final ts = await db.query('tenants', where: 'floor_id=?', whereArgs: [id]);
    for (final t in ts) {
      await deleteTenant(t['id'] as int);
    }
    await db.delete('floors', where: 'id=?', whereArgs: [id]);
  }

  // ---------- tenants ----------
  Future<List<Rec>> tenants({int? floorId, bool archived = false, String? q}) {
    final n = DateTime.now();
    final where = <String>['t.is_archived=?'];
    final args = <Object?>[n.year, n.month, n.year, n.month, archived ? 1 : 0];
    if (floorId != null) {
      where.add('t.floor_id=?');
      args.add(floorId);
    }
    if (q != null && q.trim().isNotEmpty) {
      where.add('(t.name LIKE ? OR h.name LIKE ? OR t.phone LIKE ?)');
      final like = '%${q.trim()}%';
      args.addAll([like, like, like]);
    }
    return db.rawQuery('''
      SELECT t.*, f.label AS floor_label, h.name AS house_name, h.id AS house_id,
        (SELECT status FROM rent_entries r
          WHERE r.tenant_id=t.id AND r.year=? AND r.month=?) AS cur_status,
        (SELECT amount_due FROM rent_entries r
          WHERE r.tenant_id=t.id AND r.year=? AND r.month=?) AS cur_due
      FROM tenants t JOIN floors f ON f.id=t.floor_id JOIN houses h ON h.id=f.house_id
      WHERE ${where.join(' AND ')}
      ORDER BY t.name COLLATE NOCASE''', args);
  }

  Future<Rec> tenant(int id) async {
    final r = await db.rawQuery('''
      SELECT t.*, f.label AS floor_label, h.name AS house_name
      FROM tenants t JOIN floors f ON f.id=t.floor_id JOIN houses h ON h.id=f.house_id
      WHERE t.id=?''', [id]);
    return r.first;
  }

  /// Saves a tenant. When editing, [rentMode] says what a changed rent means:
  ///  * 'none' - rent unchanged (only other details were edited);
  ///  * 'fix'  - the old rent was a typo: every month is recalculated;
  ///  * 'from' - the rent really changed starting [from]; earlier months keep
  ///             the old rent and the new rent restarts the increase clock.
  /// Payments already recorded are never lost; status is recalculated from them.
  Future<int> saveTenant(int? id, Rec v,
      {String rentMode = 'none', DateTime? from}) async {
    int tid;
    if (id == null) {
      tid = await db.insert('tenants', v);
    } else {
      tid = id;
      final old = await tenant(id);
      final upd = Map<String, Object?>.from(v);
      final rentChanged = (v['monthly_rent'] as int) != (old['monthly_rent'] as int);
      if (rentMode == 'from' && from != null && rentChanged) {
        final eff = ymd(DateTime(from.year, from.month, 1));
        await db.delete('rent_changes',
            where: 'tenant_id=? AND effective_from=?', whereArgs: [tid, eff]);
        await db.insert('rent_changes',
            {'tenant_id': tid, 'effective_from': eff, 'rent': v['monthly_rent']});
        upd['monthly_rent'] = old['monthly_rent']; // starting rent stays as it was
      }
      await db.update('tenants', upd, where: 'id=?', whereArgs: [tid]);
      if (rentMode == 'fix') {
        await recalcDues(tid, fixPayments: true);
      } else if (rentMode == 'from' && from != null) {
        await recalcDues(tid, from: from);
      }
      if ((v['due_day'] as int) != (old['due_day'] as int)) {
        // New "last day to pay": move it for this month onwards, except
        // months already fully paid.
        final n = DateTime.now();
        final rows = await db.query('rent_entries',
            where:
                "tenant_id=? AND status!='paid' AND (year>? OR (year=? AND month>=?))",
            whereArgs: [tid, n.year, n.year, n.month]);
        for (final r in rows) {
          await db.update(
              'rent_entries',
              {
                'due_date': ymd(dueDateFor(
                    r['year'] as int, r['month'] as int, v['due_day'] as int)),
              },
              where: 'id=?',
              whereArgs: [r['id']]);
        }
      }
    }
    await generateRent();
    return tid;
  }

  Future<List<RentChange>> rentChanges(int tenantId) async {
    final rows = await db.query('rent_changes',
        where: 'tenant_id=?', whereArgs: [tenantId], orderBy: 'effective_from');
    return [
      for (final r in rows)
        RentChange(DateTime.parse(r['effective_from'] as String), r['rent'] as int)
    ];
  }

  int _dueFromTenantRow(Rec t, List<RentChange> changes, int y, int m) =>
      rentDueFor(
          baseRent: t['monthly_rent'] as int,
          start: DateTime.parse(t['rent_start_date'] as String),
          changes: changes,
          year: y,
          month: m,
          everyMonths: (t['escalation_months'] as int?) ?? 0,
          percent: ((t['escalation_percent'] as num?) ?? 0).toDouble());

  /// The rent that should be due for a month, per the tenant's current rules.
  Future<int> rentFor(Rec tenant, int y, int m) async =>
      _dueFromTenantRow(tenant, await rentChanges(tenant['id'] as int), y, m);

  /// Brings every month's "rent due" in line with the tenant's current rent
  /// rules (months from [from] on, or all months). Months whose amount was
  /// edited by hand are left alone. Payments are never deleted; each month's
  /// received total and status are recalculated from its payments.
  /// With [fixPayments], a month paid in ONE go at the old (wrong) amount has
  /// that payment corrected to the new amount.
  Future<void> recalcDues(int tid, {DateTime? from, bool fixPayments = false}) async {
    final t = (await db.query('tenants', where: 'id=?', whereArgs: [tid])).first;
    final changes = await rentChanges(tid);
    final rows =
        await db.query('rent_entries', where: 'tenant_id=?', whereArgs: [tid]);
    final fromFirst = from == null ? null : DateTime(from.year, from.month, 1);
    for (final r in rows) {
      final y = r['year'] as int, m = r['month'] as int;
      final id = r['id'] as int;
      if (fromFirst != null && DateTime(y, m, 1).isBefore(fromFirst)) continue;
      if ((r['due_overridden'] as int) == 0) {
        final oldDue = r['amount_due'] as int;
        final newDue = _dueFromTenantRow(t, changes, y, m);
        if (newDue != oldDue) {
          await db.update('rent_entries', {'amount_due': newDue},
              where: 'id=?', whereArgs: [id]);
          if (fixPayments) {
            final ps =
                await db.query('payments', where: 'entry_id=?', whereArgs: [id]);
            if (ps.length == 1 && (ps.first['amount'] as int) == oldDue) {
              await db.update('payments', {'amount': newDue},
                  where: 'id=?', whereArgs: [ps.first['id']]);
            }
          }
        }
      }
      await _recompute(id);
    }
  }

  /// The ONLY place that writes a month's received total, status and paid
  /// date. They are always derived from that month's payments.
  Future<void> _recompute(int entryId) async {
    final e = (await db.query('rent_entries', where: 'id=?', whereArgs: [entryId]))
        .first;
    final ps =
        await db.query('payments', where: 'entry_id=?', whereArgs: [entryId]);
    final received = ps.fold<int>(0, (s, p) => s + (p['amount'] as int));
    final due = e['amount_due'] as int;
    final date = paymentDateFor(due, [
      for (final p in ps)
        PaymentLite(DateTime.parse(p['paid_on'] as String), p['amount'] as int)
    ]);
    await db.update(
        'rent_entries',
        {
          'amount_received': received,
          'status': statusFor(due, received),
          'payment_date': date == null ? null : ymd(date),
        },
        where: 'id=?',
        whereArgs: [entryId]);
  }

  Future<void> setArchived(int id, bool archived) async {
    if (archived) {
      await db.update('tenants',
          {'is_archived': 1, 'archived_on': ymd(today())},
          where: 'id=?', whereArgs: [id]);
    } else {
      // Don't invent unpaid months for the time the tenant was archived: rent
      // rows resume from this month. The starting rent date (which the
      // automatic increases count from) is left untouched.
      final n = today();
      await db.update(
          'tenants',
          {
            'is_archived': 0,
            'archived_on': null,
            'resumed_on': ymd(DateTime(n.year, n.month, 1)),
          },
          where: 'id=?',
          whereArgs: [id]);
      await generateRent();
    }
  }

  Future<void> deleteTenant(int id) async {
    final docs = await db.query('id_documents',
        columns: ['file_path'], where: 'tenant_id=?', whereArgs: [id]);
    final proofs = await db.rawQuery(
        'SELECT p.path FROM payment_proofs p JOIN rent_entries r ON r.id=p.entry_id WHERE r.tenant_id=?',
        [id]);
    await db.delete('tenants', where: 'id=?', whereArgs: [id]);
    await _deleteFiles(docs.map((e) => e['file_path']));
    await _deleteFiles(proofs.map((e) => e['path']));
  }

  // ---------- rent rows ----------
  /// Creates any missing monthly rent rows for every ACTIVE tenant, from the
  /// month rent tracking started up to the current month. Safe to run often.
  Future<void> generateRent() async {
    final ts = await db.query('tenants', where: 'is_archived=0');
    final now = today();
    final allChanges = await db.query('rent_changes');
    final batch = db.batch();
    for (final t in ts) {
      final start = DateTime.parse(t['rent_start_date'] as String);
      // Rows are created from the tracking start, or from the month the tenant
      // was unarchived if that is later.
      var firstRow = start;
      final resumed = t['resumed_on'] as String?;
      if (resumed != null) {
        final r = DateTime.parse(resumed);
        if (r.isAfter(firstRow)) firstRow = r;
      }
      final changes = [
        for (final c in allChanges)
          if (c['tenant_id'] == t['id'])
            RentChange(DateTime.parse(c['effective_from'] as String), c['rent'] as int)
      ];
      for (final ym in monthsBetween(firstRow, now)) {
        batch.insert(
            'rent_entries',
            {
              'tenant_id': t['id'],
              'year': ym[0],
              'month': ym[1],
              'amount_due': _dueFromTenantRow(t, changes, ym[0], ym[1]),
              'due_date': ymd(dueDateFor(ym[0], ym[1], t['due_day'] as int)),
            },
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
    await batch.commit(noResult: true);
  }

  Future<List<Rec>> ledger(int tenantId) => db.rawQuery('''
    SELECT r.*, t.late_fee_type, t.late_fee_value, t.grace_days
    FROM rent_entries r JOIN tenants t ON t.id=r.tenant_id
    WHERE r.tenant_id=? ORDER BY r.year DESC, r.month DESC''', [tenantId]);

  /// Edits a month's notes or due date only. Money fields are NOT written
  /// here: use the payment methods below.
  Future<void> updateEntry(int id, Rec v) =>
      db.update('rent_entries', v, where: 'id=?', whereArgs: [id]);

  /// Sets this month's rent by hand. It is then protected from automatic
  /// recalculation when the tenant's rent is edited later.
  Future<void> setAmountDue(Rec e, int due) async {
    await db.update('rent_entries', {'amount_due': due, 'due_overridden': 1},
        where: 'id=?', whereArgs: [e['id']]);
    await _recompute(e['id'] as int);
  }

  // ---------- payments (a month can be paid in many instalments) ----------
  Future<Map<int, List<Rec>>> paymentsForTenant(int tenantId) async {
    final rows = await db.rawQuery('''
      SELECT p.* FROM payments p JOIN rent_entries r ON r.id=p.entry_id
      WHERE r.tenant_id=? ORDER BY p.paid_on, p.id''', [tenantId]);
    final out = <int, List<Rec>>{};
    for (final r in rows) {
      out.putIfAbsent(r['entry_id'] as int, () => []).add(r);
    }
    return out;
  }

  Future<void> addPayment(int entryId,
      {required int amount,
      required String paidOn,
      String method = '',
      String reference = '',
      String note = ''}) async {
    await db.insert('payments', {
      'entry_id': entryId,
      'amount': amount,
      'paid_on': paidOn,
      'method': method,
      'reference': reference,
      'note': note,
    });
    await _recompute(entryId);
  }

  Future<void> updatePayment(Rec p, Rec v) async {
    await db.update('payments', v, where: 'id=?', whereArgs: [p['id']]);
    await _recompute(p['entry_id'] as int);
  }

  Future<void> deletePayment(Rec p) async {
    await db.delete('payments', where: 'id=?', whereArgs: [p['id']]);
    await _recompute(p['entry_id'] as int);
  }

  Future<void> clearPayments(int entryId) async {
    await db.delete('payments', where: 'entry_id=?', whereArgs: [entryId]);
    await _recompute(entryId);
  }

  /// Adds a rent row for a month that has none yet (e.g. a month before the
  /// tracking start date). Returns false if that month already exists.
  Future<bool> addRentMonth(Rec tenant, int year, int month, int amountDue) async {
    final tid = tenant['id'] as int;
    final have = await db.query('rent_entries',
        where: 'tenant_id=? AND year=? AND month=?',
        whereArgs: [tid, year, month]);
    if (have.isNotEmpty) return false;
    await db.insert('rent_entries', {
      'tenant_id': tid,
      'year': year,
      'month': month,
      'amount_due': amountDue,
      'due_date': ymd(dueDateFor(year, month, tenant['due_day'] as int)),
    });
    return true;
  }

  // ---------- payment screenshots (several per month) ----------
  Future<Map<int, List<Rec>>> proofsForTenant(int tenantId) async {
    final rows = await db.rawQuery('''
      SELECT p.* FROM payment_proofs p JOIN rent_entries r ON r.id=p.entry_id
      WHERE r.tenant_id=? ORDER BY p.id''', [tenantId]);
    final out = <int, List<Rec>>{};
    for (final r in rows) {
      out.putIfAbsent(r['entry_id'] as int, () => []).add(r);
    }
    return out;
  }

  Future<void> addProof(int entryId, String path) =>
      db.insert('payment_proofs', {'entry_id': entryId, 'path': path});

  Future<void> deleteProof(Rec p) async {
    await db.delete('payment_proofs', where: 'id=?', whereArgs: [p['id']]);
    await deletePhoto(p['path'] as String?);
  }

  // ---------- ID documents ----------
  Future<List<Rec>> idDocs(int tenantId) => db.query('id_documents',
      where: 'tenant_id=?', whereArgs: [tenantId], orderBy: 'id');

  Future<void> addIdDoc(int tenantId, String label, String path) => db
      .insert('id_documents',
          {'tenant_id': tenantId, 'label': label, 'file_path': path});

  Future<void> deleteIdDoc(Rec d) async {
    await db.delete('id_documents', where: 'id=?', whereArgs: [d['id']]);
    await deletePhoto(d['file_path'] as String?);
  }

  // ---------- expenses ----------
  Future<List<Rec>> expenses(int houseId) => db.query('expenses',
      where: 'house_id=?', whereArgs: [houseId], orderBy: 'date DESC, id DESC');

  Future<void> addExpense(Rec v) => db.insert('expenses', v);

  Future<void> deleteExpense(Rec e) async {
    await db.delete('expenses', where: 'id=?', whereArgs: [e['id']]);
    await deletePhoto(e['receipt_path'] as String?);
  }

  // ---------- reports ----------
  /// Money per floor. [month] null = the whole year.
  Future<List<Rec>> floorIncome(int year, int? month) {
    final t = ymd(today());
    return db.rawQuery('''
      SELECT f.id AS floor_id, f.label AS floor_label,
        h.id AS house_id, h.name AS house_name,
        COALESCE(SUM(r.amount_due),0) AS due,
        COALESCE(SUM(r.amount_received),0) AS collected,
        COALESCE(SUM(MAX(r.amount_due - r.amount_received, 0)),0) AS pending,
        COALESCE(SUM(CASE WHEN r.due_date < ?
          THEN MAX(r.amount_due - r.amount_received, 0) ELSE 0 END),0) AS overdue
      FROM floors f JOIN houses h ON h.id=f.house_id
      LEFT JOIN tenants t ON t.floor_id=f.id
      LEFT JOIN rent_entries r ON r.tenant_id=t.id AND r.year=?
        ${month == null ? '' : 'AND r.month=?'}
      GROUP BY f.id ORDER BY h.name COLLATE NOCASE, f.id''',
        [t, year, if (month != null) month]);
  }

  Future<Map<int, int>> expensesByHouse(int year, int? month) async {
    final rows = await db.rawQuery('''
      SELECT house_id, SUM(amount) AS total FROM expenses
      WHERE strftime('%Y', date)=? ${month == null ? '' : "AND strftime('%m', date)=?"}
      GROUP BY house_id''', [
      '$year',
      if (month != null) month.toString().padLeft(2, '0')
    ]);
    return {for (final r in rows) r['house_id'] as int: (r['total'] as int?) ?? 0};
  }

  Future<Rec> dashboard() async {
    final n = DateTime.now();
    final t = ymd(today());
    final houses = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM houses')) ??
        0;
    final tenants = Sqflite.firstIntValue(await db
            .rawQuery('SELECT COUNT(*) FROM tenants WHERE is_archived=0')) ??
        0;
    final m = (await db.rawQuery('''
      SELECT COALESCE(SUM(r.amount_due),0) AS due,
             COALESCE(SUM(r.amount_received),0) AS collected
      FROM rent_entries r JOIN tenants t ON t.id=r.tenant_id
      WHERE r.year=? AND r.month=?''', [n.year, n.month]))
        .first;
    // Same rule as the Income tab: every tenant's rent rows count, archived
    // or not, so the two screens always agree.
    final overdue = await overdueEntries();
    final overdueTenants = {for (final e in overdue) e['tid']}.length;
    return {
      'houses': houses,
      'tenants': tenants,
      'due': m['due'],
      'collected': m['collected'],
      'overdue_count': overdueTenants,
      'today': t,
    };
  }

  Future<List<Rec>> overdueEntries() => db.rawQuery('''
    SELECT r.*, t.name AS tenant_name, t.id AS tid, f.label AS floor_label,
           h.name AS house_name, t.is_archived AS archived
    FROM rent_entries r JOIN tenants t ON t.id=r.tenant_id
      JOIN floors f ON f.id=t.floor_id JOIN houses h ON h.id=f.house_id
    WHERE r.amount_received < r.amount_due AND r.due_date < ?
    ORDER BY r.due_date''', [ymd(today())]);

  Future<List<Rec>> dueSoon(int days) {
    final a = ymd(today());
    final b = ymd(today().add(Duration(days: days)));
    return db.rawQuery('''
      SELECT r.*, t.name AS tenant_name, t.id AS tid, f.label AS floor_label,
             h.name AS house_name
      FROM rent_entries r JOIN tenants t ON t.id=r.tenant_id
        JOIN floors f ON f.id=t.floor_id JOIN houses h ON h.id=f.house_id
      WHERE t.is_archived=0 AND r.amount_received < r.amount_due
        AND r.due_date >= ? AND r.due_date <= ?
      ORDER BY r.due_date''', [a, b]);
  }

  // ---------- backup / restore (one zip file: database + photos) ----------
  Future<File> createBackup() async {
    await _db!.close();
    _db = null;
    try {
      final archive = Archive();
      final dbBytes = await File(p.join(docsPath, dbName)).readAsBytes();
      archive.addFile(ArchiveFile(dbName, dbBytes.length, dbBytes));
      final photos = Directory(p.join(docsPath, 'photos'));
      if (await photos.exists()) {
        await for (final e in photos.list(recursive: true)) {
          if (e is File) {
            final bytes = await e.readAsBytes();
            final name = p.relative(e.path, from: docsPath).replaceAll('\\', '/');
            archive.addFile(ArchiveFile(name, bytes.length, bytes));
          }
        }
      }
      final data = ZipEncoder().encode(archive);
      final tmp = await getTemporaryDirectory();
      final stamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
      final out = File(p.join(tmp.path, 'RentTracker_backup_$stamp.zip'));
      await out.writeAsBytes(data!);
      return out;
    } finally {
      await _open();
    }
  }

  /// Replaces ALL current data with the contents of the backup zip.
  Future<void> restoreBackup(File zip) async {
    final archive = ZipDecoder().decodeBytes(await zip.readAsBytes());
    final hasDb = archive.files.any((f) => f.isFile && f.name == dbName);
    if (!hasDb) {
      throw const FormatException('This is not a Rent Tracker backup file.');
    }
    await _db!.close();
    _db = null;
    try {
      final photos = Directory(p.join(docsPath, 'photos'));
      if (await photos.exists()) await photos.delete(recursive: true);
      for (final side in ['-wal', '-shm', '-journal']) {
        final s = File(p.join(docsPath, '$dbName$side'));
        if (await s.exists()) await s.delete();
      }
      for (final f in archive.files) {
        if (!f.isFile) continue;
        final ok = f.name == dbName ||
            (f.name.startsWith('photos/') && !f.name.contains('..'));
        if (!ok) continue;
        final dest = File(p.join(docsPath, f.name));
        await dest.parent.create(recursive: true);
        await dest.writeAsBytes(f.content as List<int>);
      }
    } finally {
      await _open();
    }
    await generateRent();
  }
}
