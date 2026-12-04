import 'dart:convert';

import 'gpa_rules.dart';
import 'grade_archive.dart';
import 'prediction_plan.dart';

bool validCredits(double? value) =>
    value != null && value.isFinite && value > 0;

typedef Weighted = ({double points, double credits});
double? weightedMean(Weighted value) =>
    value.credits > 0 ? value.points / value.credits : null;

class GradeStatistics {
  const GradeStatistics({
    required this.gpa,
    required this.numeric,
    required this.numericTotal,
    required this.numericCount,
    required this.earnedCredits,
    required this.passed,
    required this.total,
    required this.excluded,
    required this.scoreBands,
    required this.pointBands,
    required this.scoreCreditBands,
    required this.pointCreditBands,
    required this.counted,
    required this.scoreDistribution,
  });
  final Weighted gpa;
  final Weighted numeric;
  final double numericTotal;
  final int numericCount;
  final double earnedCredits;
  final int passed;
  final int total;
  final int excluded;
  final Map<String, int> scoreBands;
  final Map<String, int> pointBands;
  final Map<String, double> scoreCreditBands;
  final Map<String, double> pointCreditBands;
  final List<ArchiveGrade> counted;
  final Map<String, ({int count, double credits})> scoreDistribution;

  Map<String, ({int count, double credits})> get pointDistribution {
    final bands = _emptyDistribution(const [
      '0–<2',
      '2–<3',
      '3–<3.5',
      '3.5–<4',
      '4–4.1',
    ]);
    for (final grade in counted) {
      final point = grade.points!;
      final label = point < 2
          ? '0–<2'
          : point < 3
          ? '2–<3'
          : point < 3.5
          ? '3–<3.5'
          : point < 4
          ? '3.5–<4'
          : '4–4.1';
      _countDistribution(bands, label, grade.credits);
    }
    return bands;
  }

  double? get average => numericCount == 0 ? null : numericTotal / numericCount;
  double? impact(ArchiveGrade course) {
    if (gpa.credits <= course.credits!) return null;
    return weightedMean(gpa)! -
        (gpa.points - course.points! * course.credits!) /
            (gpa.credits - course.credits!);
  }
}

Map<String, ({int count, double credits})> _emptyDistribution(
  List<String> labels,
) => {for (final label in labels) label: (count: 0, credits: 0.0)};

void _countDistribution(
  Map<String, ({int count, double credits})> bands,
  String label,
  double? credit,
) {
  final prior = bands[label]!;
  bands[label] = (
    count: prior.count + 1,
    credits: prior.credits + (credit ?? 0),
  );
}

class LearningEngine {
  const LearningEngine();
  static const rules = NwpuGpaRules();

  GradeStatistics statistics(Iterable<ArchiveGrade> records, {String? term}) {
    final unique = {
      for (final row in records) jsonEncode([row.term, row.fields]): row,
    }.values;
    final identityCount = <String, int>{};
    final nameCount = <String, int>{};
    final namesWithoutId = <String>{};
    final attemptCount = <String, int>{};
    Iterable<String> keys(ArchiveGrade row) sync* {
      if (row.courseId case final id? when id.isNotEmpty) yield 'id:$id';
      if (row.code case final code? when code.trim().isNotEmpty) {
        yield 'code:${code.trim().toUpperCase()}';
      }
    }

    for (final row in unique) {
      if (!row.adopted) continue;
      nameCount.update(row.name, (count) => count + 1, ifAbsent: () => 1);
      if (row.attempt case final attempt? when attempt.startsWith('grade:')) {
        attemptCount.update(attempt, (count) => count + 1, ifAbsent: () => 1);
      }
      final rowKeys = keys(row).toList();
      if (rowKeys.isEmpty) namesWithoutId.add(row.name);
      for (final key in rowKeys) {
        identityCount.update(key, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    var points = 0.0, credits = 0.0, score = 0.0, scoreCredits = 0.0;
    var numericTotal = 0.0, earned = 0.0;
    var numericCount = 0, passed = 0, total = 0, excluded = 0;
    final scored = <String, int>{};
    final gradePoints = <String, int>{};
    final scoredCredits = <String, double>{};
    final gradePointCredits = <String, double>{};
    final counted = <ArchiveGrade>[];
    final scoreDistribution = _emptyDistribution(const [
      '<60',
      '60–69',
      '70–79',
      '80–89',
      '90–100',
    ]);
    for (final row in unique.where((row) => term == null || row.term == term)) {
      total++;
      final stableKeys = keys(row).toList();
      final repeated =
          stableKeys.any((key) => (identityCount[key] ?? 0) > 1) ||
          namesWithoutId.contains(row.name) && (nameCount[row.name] ?? 0) > 1;
      final ambiguous =
          (attemptCount[row.attempt] ?? 0) > 1 ||
          repeated && row.counts == null;
      final credit = validCredits(row.credits) ? row.credits! : null;
      final grade = rules.percentage(row.score);
      final passedRecord = rules.passed(row.score);
      final useForScore =
          row.adopted && !ambiguous && (!repeated || row.counts == true);
      // Repeated attempts are used for credit/pass totals only when confirmed by
      // the official participation flag. A course name never chooses an attempt.
      if (passedRecord == true && useForScore) {
        passed++;
        earned += credit ?? 0;
      }
      if (grade != null && useForScore) {
        numericTotal += grade;
        numericCount++;
        final bin = grade < 60
            ? '<60'
            : grade < 70
            ? '60–69'
            : grade < 80
            ? '70–79'
            : grade < 90
            ? '80–89'
            : '90–100';
        _countDistribution(scoreDistribution, bin, credit);
        final label = NwpuGpaRules.bands
            .firstWhere((band) => grade >= band.minimum)
            .label;
        scored.update(label, (count) => count + 1, ifAbsent: () => 1);
        if (credit != null) {
          scoredCredits.update(
            label,
            (sum) => sum + credit,
            ifAbsent: () => credit,
          );
          score += grade * credit;
          scoreCredits += credit;
        }
      }
      final official = row.points;
      if (credit == null || official == null) {
        excluded++;
        continue;
      }
      counted.add(row);
      points += credit * official;
      credits += credit;
      final interval = official == 0
          ? '0'
          : official < 2
          ? '大于0–低于2'
          : official < 3
          ? '2–低于3'
          : official < 4
          ? '3–低于4'
          : '4–4.1';
      gradePoints.update(interval, (count) => count + 1, ifAbsent: () => 1);
      gradePointCredits.update(
        interval,
        (sum) => sum + credit,
        ifAbsent: () => credit,
      );
    }
    return GradeStatistics(
      gpa: (points: points, credits: credits),
      numeric: (points: score, credits: scoreCredits),
      numericTotal: numericTotal,
      numericCount: numericCount,
      earnedCredits: earned,
      passed: passed,
      total: total,
      excluded: excluded,
      scoreBands: scored,
      pointBands: gradePoints,
      scoreCreditBands: scoredCredits,
      pointCreditBands: gradePointCredits,
      counted: counted,
      scoreDistribution: scoreDistribution,
    );
  }

  List<PredictionCourse> active(Iterable<PredictionCourse> courses) {
    final seen = <String>{};
    return [
      for (final course in courses)
        if (seen.add(course.courseRecordId ?? course.id) &&
            course.counts == true)
          course,
    ];
  }

  ({Weighted planned, Weighted total, int missing}) predict(
    Weighted actual,
    Iterable<PredictionCourse> courses,
  ) {
    var points = 0.0, credits = 0.0, missing = 0;
    for (final course in active(courses)) {
      final gp = rules.points(course.grade);
      if (gp == null || !validCredits(course.credits)) {
        missing++;
        continue;
      }
      credits += course.credits!;
      points += course.credits! * gp;
    }
    return (
      planned: (points: points, credits: credits),
      total: (
        points: actual.points + points,
        credits: actual.credits + credits,
      ),
      missing: missing,
    );
  }

  ({
    bool ready,
    bool feasible,
    double? required,
    double? maximum,
    double? exampleGpa,
    Map<String, String> example,
  })
  target(Weighted actual, Iterable<PredictionCourse> courses, double target) {
    const incomplete = (
      ready: false,
      feasible: false,
      required: null,
      maximum: null,
      exampleGpa: null,
      example: <String, String>{},
    );
    if (!target.isFinite || target < 0 || target > NwpuGpaRules.maximum) {
      return incomplete;
    }
    final considered = active(courses);
    var fixedPoints = actual.points,
        fixedCredits = actual.credits,
        freeCredits = 0.0;
    final unlocked = <PredictionCourse>[];
    final example = <String, String>{};
    for (final course in considered) {
      if (!validCredits(course.credits)) return incomplete;
      if (course.locked) {
        final point = rules.points(course.grade);
        if (point == null) return incomplete;
        fixedPoints += course.credits! * point;
        fixedCredits += course.credits!;
        example[course.id] = course.grade;
      } else {
        unlocked.add(course);
        freeCredits += course.credits!;
        example[course.id] = '95';
      }
    }
    final credits = fixedCredits + freeCredits;
    if (credits == 0) return incomplete;
    var points = fixedPoints + freeCredits * NwpuGpaRules.maximum;
    final maximum = points / credits;
    final goal = target * credits;
    const tolerance = 1e-9;
    final required = freeCredits == 0
        ? null
        : (goal - fixedPoints) / freeCredits;
    final feasible = points + tolerance >= goal;
    if (!feasible) {
      return (
        ready: true,
        feasible: false,
        required: required,
        maximum: maximum,
        exampleGpa: null,
        example: const {},
      );
    }
    for (final course in unlocked) {
      for (final band in NwpuGpaRules.bands.reversed) {
        final candidate =
            points - course.credits! * (NwpuGpaRules.maximum - band.points);
        if (candidate + tolerance < goal) continue;
        points = candidate;
        example[course.id] = band.minimum.toStringAsFixed(0);
        break;
      }
    }
    // Re-evaluate the discrete example using the same conversion and weights.
    var verified = fixedPoints;
    for (final course in unlocked) {
      verified += course.credits! * rules.points(example[course.id])!;
    }
    if (verified + tolerance < goal) return incomplete;
    return (
      ready: true,
      feasible: true,
      required: required,
      maximum: maximum,
      exampleGpa: verified / credits,
      example: example,
    );
  }
}
