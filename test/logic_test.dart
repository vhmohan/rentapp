import 'package:flutter_test/flutter_test.dart';
import 'package:rent_tracker/logic.dart';

void main() {
  test('status', () {
    expect(statusFor(15000, 15000), 'paid');
    expect(statusFor(15000, 20000), 'paid');
    expect(statusFor(15000, 5000), 'partial');
    expect(statusFor(15000, 0), 'unpaid');
  });

  test('due date clamps to month end', () {
    expect(dueDateFor(2026, 2, 31), DateTime(2026, 2, 28));
    expect(dueDateFor(2026, 4, 31), DateTime(2026, 4, 30));
    expect(dueDateFor(2026, 3, 5), DateTime(2026, 3, 5));
  });

  test('months between crosses year', () {
    final m = monthsBetween(DateTime(2025, 11, 20), DateTime(2026, 2, 1));
    expect(m, [
      [2025, 11],
      [2025, 12],
      [2026, 1],
      [2026, 2]
    ]);
    expect(monthsBetween(DateTime(2026, 3, 1), DateTime(2026, 2, 1)), isEmpty);
  });

  test('rent increase: 5% every 11 months', () {
    int r(int y, int m) => rentForMonth(
        baseRent: 15000,
        start: DateTime(2026, 1, 1),
        year: y,
        month: m,
        everyMonths: 11,
        percent: 5);
    expect(r(2026, 1), 15000);
    expect(r(2026, 11), 15000); // 10 months after start
    expect(r(2026, 12), 15750); // 11 months after start
    expect(r(2027, 10), 15750);
    expect(r(2027, 11), 16538); // second increase, on top of the new rent
    expect(
        rentForMonth(
            baseRent: 15000,
            start: DateTime(2026, 1, 1),
            year: 2030,
            month: 1,
            everyMonths: 0,
            percent: 5),
        15000);
  });

  test('next increase month', () {
    expect(nextIncreaseMonth(DateTime(2026, 1, 1), DateTime(2026, 5, 10), 11),
        DateTime(2026, 12, 1));
    expect(nextIncreaseMonth(DateTime(2026, 1, 1), DateTime(2026, 12, 1), 11),
        DateTime(2027, 11, 1));
  });

  test('late fee', () {
    final due = DateTime(2026, 3, 5);
    expect(
        lateFee(
            type: 'flat',
            value: 500,
            graceDays: 2,
            dueDate: due,
            refDate: DateTime(2026, 3, 7)),
        0);
    expect(
        lateFee(
            type: 'flat',
            value: 500,
            graceDays: 2,
            dueDate: due,
            refDate: DateTime(2026, 3, 8)),
        500);
    expect(
        lateFee(
            type: 'per_day',
            value: 100,
            graceDays: 0,
            dueDate: due,
            refDate: DateTime(2026, 3, 9)),
        400);
    expect(
        lateFee(
            type: 'none',
            value: 100,
            graceDays: 0,
            dueDate: due,
            refDate: DateTime(2026, 3, 9)),
        0);
  });
}
