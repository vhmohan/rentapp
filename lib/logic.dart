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
