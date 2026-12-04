import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/local_item.dart';

LocalItem item(TimePrecision precision, {String? date, int? start, int? end}) =>
    LocalItem(
      id: 'fixture',
      kind: ItemKind.schedule,
      title: '示例事项',
      source: ItemSource.manual,
      precision: precision,
      completeness: DataCompleteness.partial,
      updatedAtUtcMs: 1,
      civilDate: date,
      startsAtUtcMs: start,
      endsAtUtcMs: end,
    );

void main() {
  test('unknown time and missing end time stay unknown', () {
    expect(() => item(TimePrecision.unknown).validate(), returnsNormally);
    expect(
      () => item(TimePrecision.date, date: '2028-02-29').validate(),
      returnsNormally,
    );
    expect(
      () => item(TimePrecision.minute, date: '2026-01-01', start: 1).validate(),
      returnsNormally,
    );
  });

  test('invalid calendar dates and inconsistent precision are rejected', () {
    expect(
      () => item(TimePrecision.date, date: '2026-02-29').validate(),
      throwsArgumentError,
    );
    expect(
      () => item(TimePrecision.date, date: '2026-02-20', start: 10).validate(),
      throwsArgumentError,
    );
    expect(
      () => item(
        TimePrecision.minute,
        date: '2026-02-20',
        start: 10,
        end: 9,
      ).validate(),
      throwsArgumentError,
    );
    expect(
      () => item(TimePrecision.unknown, end: 9).validate(),
      throwsArgumentError,
    );
  });
}
