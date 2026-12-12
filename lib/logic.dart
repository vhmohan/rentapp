// Pure business rules (no Flutter, no database) so they are easy to test.

/// paid / partial / unpaid, from the amount due and amount received.
String statusFor(int due, int received) {
  if (due > 0 && received >= due) return 'paid';
  if (received > 0) return 'partial';
  return 'unpaid';
}

int daysInMonth(int y, int m) => DateTime(y, m + 1, 0).day;

/// The agreed last day to pay for a month. Day 31 becomes the 28th/30th in
/// shorter months.
DateTime dueDateFor(int y, int m, int dueDay) {
  final last = daysInMonth(y, m);
  return DateTime(y, m, dueDay > last ? last : dueDay);
}

/// Whole days from [a] to [b] (positive if b is after a). Ignores time of day
/// and daylight-saving shifts.
int dayDiff(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day)
        .difference(DateTime.utc(a.year, a.month, a.day))
        .inDays;

/// Every [year, month] from [start]'s month up to and including [now]'s month.
List<List<int>> monthsBetween(DateTime start, DateTime now) {
  final out = <List<int>>[];
  var y = start.year, m = start.month;
  while (y < now.year || (y == now.year && m <= now.month)) {
    out.add([y, m]);
    m++;
    if (m > 12) {
      m = 1;
      y++;
    }
  }
  return out;
}

/// Rent for a given month when the rent goes up automatically, e.g. 5% every
/// 11 months. [baseRent] is the rent in the [start] month; each increase is
/// applied on top of the previous (current) rent and rounded to whole rupees.
int rentForMonth({
  required int baseRent,
  required DateTime start,
  required int year,
  required int month,
  required int everyMonths,
  required double percent,
}) {
  if (everyMonths <= 0 || percent <= 0) return baseRent;
  final elapsed = (year - start.year) * 12 + (month - start.month);
  if (elapsed < everyMonths) return baseRent;
  final steps = elapsed ~/ everyMonths;
  var r = baseRent;
  for (var i = 0; i < steps; i++) {
    r = (r * (100 + percent) / 100).round();
  }
  return r;
}

/// First day of the month when the next automatic increase applies.
DateTime nextIncreaseMonth(DateTime start, DateTime now, int every) {
  final elapsed = (now.year - start.year) * 12 + (now.month - start.month);
  final steps = elapsed < 0 ? 0 : elapsed ~/ every;
  return DateTime(start.year, start.month + (steps + 1) * every, 1);
}

/// Late fee for one rent row. [type] is 'none', 'flat' or 'per_day'.
/// [refDate] is the payment date, or today if still unpaid.
int lateFee({
  required String type,
  required int value,
  required int graceDays,
  required DateTime dueDate,
  required DateTime refDate,
}) {
  if (type == 'none' || value <= 0) return 0;
  final late = dayDiff(dueDate, refDate) - graceDays;
  if (late <= 0) return 0;
  return type == 'flat' ? value : value * late;
}
