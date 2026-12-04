import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/course_notices.dart';
import 'package:studyflow/domain/reminders.dart';
import 'fixtures/widget_projection_fixture.dart';

void main() {
  final origin = DateTime.utc(2026, 12, 1);
  final now = DateTime(2026, 11, 30, 9);
  final rules = ReminderRules(enabled: true);
  final base = defaultAcademic();

  AcademicSnapshot altered(AdjustmentKind kind, [DateTime? target]) =>
      AcademicSnapshot([
        ...base.records.values,
        AcademicRecord<CourseAdjustment>(
          id: 'correction',
          termId: 'term-2026a',
          parentId: 'p-algebra',
          data: CourseAdjustment(
            type: kind,
            scope: AdjustmentScope(ScopeKind.single, date: origin),
            baseRevision: 1,
            baseCourseId: 'c-algebra',
            target: target,
          ),
          createdAt: 1,
          updatedAt: 1,
          revision: 1,
        ),
      ]);

  List<ReminderEntry> entries(AcademicSnapshot snapshot) =>
      const ReminderPlanner()
          .plan(items: [], academic: snapshot, rules: rules, now: now)
          .where((entry) => entry.item == 'c-algebra')
          .toList();

  test(
    'official omissions are silent; confirmed cancellation removes existing alarm',
    () {
      final cancelled = altered(AdjustmentKind.cancel);
      expect(
        entries(base).where((entry) => entry.day == '2026-12-01'),
        hasLength(1),
      );
      expect(
        entries(cancelled).where((entry) => entry.day == '2026-12-01'),
        isEmpty,
      );
      expect(
        courseChanges(
          before: base,
          after: cancelled,
          termId: 'term-2026a',
          now: now,
        ),
        isEmpty,
      );
      final notice = courseChanges(
        before: base,
        after: cancelled,
        termId: 'term-2026a',
        now: now,
        explicitCancellation: true,
      ).single;
      expect(notice.title, contains('停课'));
    },
  );

  test('reschedule and makeup distinguish original and new reminders', () {
    final next = DateTime.utc(2026, 12, 2);
    final moved = altered(AdjustmentKind.change, next);
    expect(entries(moved).where((entry) => entry.day == '2026-12-01'), isEmpty);
    expect(
      entries(moved).where((entry) => entry.day == '2026-12-02'),
      hasLength(2),
    );
    final makeup = altered(AdjustmentKind.makeup, next);
    expect(
      entries(makeup).where((entry) => entry.day == '2026-12-01'),
      hasLength(1),
    );
    expect(
      entries(makeup).where((entry) => entry.day == '2026-12-02'),
      hasLength(2),
    );
    expect(
      courseChanges(
        before: base,
        after: makeup,
        termId: 'term-2026a',
        now: now,
        explicitSupplement: true,
      ).single.title,
      contains('补课'),
    );
  });

  test('first-class reminder occurs on the preceding Sunday only', () {
    final sunday = DateTime(2026, 9, 6, 19);
    final milestones = courseMilestones(
      base,
      sunday.subtract(const Duration(hours: 1)),
      sunday.add(const Duration(hours: 1)),
    ).toList();
    expect(milestones, hasLength(2));
    expect(
      milestones.every((entry) => entry.at == sunday && entry.type == '首次上课'),
      isTrue,
    );
    expect(
      courseMilestones(
        base,
        sunday.add(const Duration(minutes: 1)),
        sunday.add(const Duration(days: 7)),
      ),
      isEmpty,
    );
  });

  test('changed-course lead and first-class timing retain separate rules', () {
    final configured = ReminderRules.fromJson(
      rules
          .copyWith(
            changedCourseOffsets: [25],
            offsets: {
              ReminderKind.course: [90],
            },
            courseMilestoneMinute: 18 * 60 + 15,
            resumeClass: false,
          )
          .toJson(),
    );
    expect(configured.resolve(ReminderKind.course, null), [90]);
    final changed = const ReminderPlanner()
        .plan(
          items: [],
          academic: altered(AdjustmentKind.change, DateTime.utc(2026, 12, 2)),
          rules: configured,
          now: now,
        )
        .singleWhere(
          (entry) => entry.item == 'c-algebra' && entry.day == '2026-12-02',
        );
    expect(changed.event.difference(changed.at).inMinutes, 25);

    final sunday = DateTime(2026, 9, 6, 18, 15);
    List<ReminderEntry> firstClass(ReminderRules next) =>
        const ReminderPlanner()
            .plan(items: [], academic: base, rules: next, now: sunday)
            .where((entry) => entry.title.startsWith('首次上课 · '))
            .toList();
    expect(firstClass(configured).map((entry) => entry.at), [sunday, sunday]);
    expect(firstClass(configured.copyWith(firstClass: false)), isEmpty);
  });
}
