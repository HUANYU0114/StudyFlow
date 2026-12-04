import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/learning_state.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/domain/learning/gpa_rules.dart';
import 'package:studyflow/domain/learning/grade_archive.dart';
import 'package:studyflow/domain/learning/learning_engine.dart';
import 'package:studyflow/domain/learning/prediction_plan.dart';
import 'package:studyflow/domain/local_item.dart';

ArchiveGrade row(
  String term,
  String code,
  String? score,
  double? points,
  double? credits, {
  bool? counts,
  String? attempt,
  bool adopted = true,
}) => ArchiveGrade(term, {
  'name': '示例 $code',
  'courseCode': code,
  'score': score,
  'points': points,
  'credits': credits,
  'adopted': adopted,
  'countsTowardGpa': ?counts,
  'attemptId': ?attempt,
});

void main() {
  const rules = NwpuGpaRules();
  const engine = LearningEngine();

  test(
    'independent boundary table covers decimal transitions and all levels',
    () {
      final expected = {
        '100': 4.1,
        '95': 4.1,
        '94.99': 3.9,
        '90': 3.9,
        '89.99': 3.7,
        '85': 3.7,
        '84.99': 3.3,
        '81': 3.3,
        '80.99': 3.0,
        '78': 3.0,
        '77.99': 2.7,
        '75': 2.7,
        '74.99': 2.3,
        '72': 2.3,
        '71.99': 2.0,
        '68': 2.0,
        '67.99': 1.7,
        '64': 1.7,
        '63.99': 1.3,
        '60': 1.3,
        '59.99': 0.0,
        '0': 0.0,
        '优秀': 4.0,
        '良好': 3.0,
        '中等': 2.0,
        '及格': 1.3,
        '不及格': 0.0,
      };
      for (final entry in expected.entries) {
        expect(rules.points(entry.key), entry.value, reason: entry.key);
      }
      for (final grade in ['P', 'NP', '免修']) {
        expect(rules.excluded(grade), isTrue);
        expect(rules.points(grade), isNull);
      }
      for (final grade in ['101', '-0.1', 'NaN', 'Infinity', '']) {
        expect(rules.points(grade), isNull);
      }
    },
  );

  test(
    'academic metrics keep separate denominators, zero and missing distinct',
    () {
      final entries = [
        row('211', 'A', '90', 3.8, 3, counts: true),
        row('211', 'B', '50', 0, 1, counts: true),
        row('212', 'C', '优秀', 4, 2, counts: true),
        row('212', 'D', '80', null, 2),
        row('212', 'E', 'P', 4, 1, counts: false),
        row('212', 'F', 'NP', 0, 2),
        row('212', 'G', '免修', 4, 1, adopted: false),
        row('unclassified', 'H', '95', 4.1, -1),
        row('unclassified', 'I', '', null, 0),
      ];
      final all = engine.statistics(entries);
      expect(weightedMean(all.gpa), closeTo(27.4 / 10, 1e-10));
      expect(weightedMean(all.numeric), closeTo(480 / 6, 1e-10));
      expect(all.average, 78.75);
      expect(all.passed, 5);
      expect(all.earnedCredits, 8);
      expect(all.excluded, 3);
      expect(all.gpa.credits, 10);
      expect(
        weightedMean(engine.statistics(entries, term: '211').gpa),
        closeTo(2.85, 1e-10),
      );
      expect(engine.statistics(entries, term: 'unclassified').numericCount, 1);
      expect(weightedMean(engine.statistics([]).gpa), isNull);
    },
  );

  test(
    'distinct graded attempts participate and identical rows are deduplicated',
    () {
      final old = row('211', 'SYN', '85', 3.7, 3, attempt: 'grade:1');
      final next = row('212', 'SYN', '90', 3.9, 3, attempt: 'grade:2');
      final raw = [old, next, old];
      expect(engine.statistics(raw).total, 2);
      expect(
        weightedMean(engine.statistics(raw, term: '211').gpa),
        closeTo(3.7, 1e-10),
      );
      expect(weightedMean(engine.statistics(raw).gpa), closeTo(3.8, 1e-10));
      final confirmed = row(
        '212',
        'SYN',
        '90',
        3.8,
        3,
        counts: true,
        attempt: 'grade:2',
      );
      expect(
        weightedMean(engine.statistics([old, confirmed]).gpa),
        closeTo(3.75, 1e-10),
      );
    },
  );

  test(
    'forecast and discrete target respect locked, ignored and duplicate rows',
    () {
      const start = (points: 12.0, credits: 4.0);
      const planned = [
        PredictionCourse(
          id: 'first',
          courseRecordId: 'one',
          name: '已确定',
          credits: 2,
          grade: '良好',
          locked: true,
        ),
        PredictionCourse(
          id: 'copy',
          courseRecordId: 'one',
          name: '重复',
          credits: 2,
          grade: '100',
        ),
        PredictionCourse(id: 'second', name: '未来', credits: 3, grade: '95'),
        PredictionCourse(
          id: 'third',
          name: '旁听',
          credits: 5,
          grade: '100',
          counts: false,
        ),
      ];
      final forecast = engine.predict(start, planned);
      expect(forecast.total.credits, 9);
      expect(weightedMean(forecast.total), closeTo(30.3 / 9, 1e-10));
      final target = engine.target(start, planned, 3.2);
      expect(target.ready, isTrue);
      expect(target.feasible, isTrue);
      expect(target.required, closeTo(3.6, 1e-10));
      expect(target.maximum, closeTo(30.3 / 9, 1e-10));
      expect(target.example, {'first': '良好', 'second': '85'});
      expect(target.exampleGpa, closeTo(29.1 / 9, 1e-10));
      expect(engine.target(start, planned, 3.5).feasible, isFalse);
      expect(
        engine.target(start, const [
          PredictionCourse(id: 'missing', name: '待补', locked: true),
        ], 3).ready,
        isFalse,
      );
    },
  );

  test(
    'old v4 grade data survives persistent plan create, rename and tombstone',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'studyflow-learning-test-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}${Platform.pathSeparator}studyflow.sqlite');
      var db = StudyFlowDatabase(NativeDatabase(file));
      var repository = AcademicRepository(db);
      await repository.saveImportedGrades([
        ImportedGradeSheet('211', [row('211', 'A', '80', 3, 2).fields]),
      ], null);
      await db.close();

      db = StudyFlowDatabase(NativeDatabase(file));
      addTearDown(db.close);
      repository = AcademicRepository(db);
      final first = await repository.save(
        PredictionPlan('第一方案', const [
          PredictionCourse(
            id: 'manual-1',
            name: '独立预测',
            credits: 2.5,
            grade: '良好',
            locked: true,
          ),
        ]),
      );
      final renamed = await repository.save(
        PredictionPlan('已重命名', first.data.courses),
        previous: first,
      );
      final second = await repository.save(PredictionPlan('第二方案', const []));
      await repository.deletePredictionPlan(second);
      await expectLater(
        repository.deletePredictionPlan(first),
        throwsFormatException,
      );
      final snapshot = await repository.read();
      expect(
        snapshot.of<ImportedGradeSheet>().single.data.rows.single['score'],
        '80',
      );
      expect(snapshot.of<PredictionPlan>().single.id, renamed.id);
      expect(
        snapshot.of<PredictionPlan>().single.data.courses.single.locked,
        isTrue,
      );
      expect(
        snapshot
            .read<PredictionPlan>(second.id, includeDeleted: true)
            ?.deletedAt,
        isNotNull,
      );
      expect(db.schemaVersion, 9);
    },
  );

  test(
    'course candidates use official term/course code and one record per course',
    () {
      AcademicRecord<AcademicData> record(
        String id,
        AcademicData data, {
        String? term,
        String? source,
        String? parent,
      }) => AcademicRecord(
        id: id,
        data: data,
        termId: term,
        parentId: parent,
        sourceId: source,
        source: ItemSource.official,
        createdAt: 1,
        updatedAt: 1,
        revision: 1,
      );
      final date = DateTime.utc(2026, 1, 5);
      final snapshot = AcademicSnapshot([
        record(
          'term',
          AcademicTerm(
            season: TermSeason.spring,
            dates: DayRange(date, date),
            firstWeek: date,
            weekCount: 1,
          ),
          source: 'jwxt:term:211',
        ),
        record(
          'one',
          const CourseDetails(name: '同名', code: 'A', credits: 2),
          term: 'term',
          source: 'jwxt:211:c:a',
        ),
        record(
          'two',
          const CourseDetails(name: '同名', code: 'B', credits: 3),
          term: 'term',
          source: 'jwxt:211:c:b',
        ),
        record(
          'two-copy',
          const CourseDetails(name: '同名', code: 'B', credits: 3),
          term: 'term',
          source: 'jwxt:211:c:b',
        ),
        record(
          'grade',
          ImportedGradeSheet('211', [row('211', 'A', '85', 3.7, 2).fields]),
        ),
      ]);
      final state = LearningState(snapshot);
      expect(state.candidates.map((item) => item.id), ['two']);
      expect(state.candidates.single.credits, 3);
    },
  );
}
