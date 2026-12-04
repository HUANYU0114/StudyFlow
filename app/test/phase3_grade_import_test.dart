import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/academic_repository.dart';
import 'package:studyflow/data/grade_import.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/domain/academic.dart';
import 'package:studyflow/integrations/education_boundary.dart';

Map<String, Object?> score(
  Object value, {
  String name = '合成课程',
  int id = 42,
  double? credits = 2,
  bool adopted = true,
}) => {
  'course': {'id': id, 'nameZh': name, 'credits': credits},
  'gaGrade': value,
  'published': adopted,
};

String batch(Map<String, List<Object?>> terms) =>
    jsonEncode({'semesterId2studentGrades': terms});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'manual reader forwards explicit scope and never upgrades partial data',
    () async {
      const channel = MethodChannel('app.studyflow.mobile/education');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var loads = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'loadEducation') {
          loads++;
          expect((call.arguments as Map)['manualGrades'], true);
          return 'loaded';
        }
        if (call.method == 'closeEducation') return null;
        return jsonEncode({
          'status': 'partial',
          'structured': {
            'semesterId2studentGrades': {
              '211': [score('优秀')],
            },
          },
        });
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final result = await EducationBoundary().collectGrades(
        terms: [],
        cancelled: () => false,
        manual: true,
      );
      expect(loads, 1);
      expect(result.status, 'partial');
      expect(result.hasRecords, isTrue);
    },
  );

  test(
    'large grade archives are reassembled from bounded native replies',
    () async {
      const channel = MethodChannel('app.studyflow.mobile/education');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final serialized = jsonEncode({
        'status': 'ok',
        'gradeCoverage': 'archive',
        'shape': 'groups',
        'structured': {
          'semesterId2studentGrades': {
            '211': [
              for (var i = 0; i < 200; i++)
                {...score(i % 100), 'recordId': i, 'gradeDetail': '构成' * 120},
            ],
            '212': [],
          },
        },
      });
      var pieces = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'loadEducation') return 'loaded';
        if (call.method == 'closeEducation') return null;
        final script = call.arguments as String;
        final span = !script.startsWith('window[Symbol.for')
            ? null
            : RegExp(r'\.slice\((\d+), (\d+)\)').firstMatch(script);
        if (span == null) {
          return jsonEncode({
            'status': 'grade_chunks',
            'length': serialized.length,
          });
        }
        pieces++;
        final piece = serialized.substring(
          int.parse(span[1]!),
          int.parse(span[2]!),
        );
        expect(piece.length, lessThanOrEqualTo(24000));
        return jsonEncode(piece);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final result = await EducationBoundary().collectGrades(
        terms: [],
        cancelled: () => false,
      );
      expect(result.status, 'ok');
      expect(pieces, greaterThan(1));
      expect(
        (result.structured!['semesterId2studentGrades'] as Map)['211'],
        hasLength(200),
      );
      expect(result.body['gradeDiagnostics'].toString(), contains('空结果 1'));
      expect(
        result.body['gradeDiagnostics'].toString(),
        isNot(contains('合成课程')),
      );
    },
  );

  test(
    'official grade fallback reads offered terms serially and keeps successes',
    () async {
      const channel = MethodChannel('app.studyflow.mobile/education');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final scopes = <String>[];
      var open = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'loadEducation':
            expect(open, isFalse);
            open = true;
            return 'loaded';
          case 'closeEducation':
            open = false;
            return null;
          case 'evalEducation':
            final script = call.arguments as String;
            final scope = script.substring(
              script.lastIndexOf(', ') + 2,
              script.length - 1,
            );
            scopes.add(scope);
            return jsonEncode(switch (scope) {
              'null' => {
                'status': 'term_catalog',
                'terms': [
                  {'id': '212', 'label': '当前学期'},
                  {'id': '211', 'label': '历史学期'},
                  {'id': '210', 'label': '更早学期'},
                ],
                'records': [
                  {'courseName': '未分类示例', 'rawGrade': '合格'},
                ],
              },
              '"212"' => {'status': 'empty'},
              '"211"' => {
                'status': 'ok',
                'structured': {
                  'semesterId2studentGrades': {
                    '211': [score(92)],
                  },
                },
              },
              _ => {'status': 'parse_error'},
            });
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final result = await EducationBoundary().collectGrades(
        terms: [],
        cancelled: () => false,
      );
      expect(scopes, ['null', '"212"', '"211"', '"210"']);
      expect(open, isFalse);
      expect(result.status, 'partial');
      expect(result.hasRecords, isTrue);
      expect(result.body['failedTerms'], 1);
      expect(result.body['termLabels'], containsPair('211', '历史学期'));
      expect(
        (result.structured!['semesterId2studentGrades'] as Map).keys,
        unorderedEquals(['211', 'unclassified']),
      );
    },
  );

  test(
    'archive preserves stable retakes, unclassified rows and prior results',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = AcademicRepository(database);
      final service = GradeImportService(repository);
      final first = {...score(82), 'recordId': 80};
      final second = {...score(82), 'recordId': 81};
      final input = batch({
        '212': [],
        '211': [first, first, second],
        '': [score('合格')],
      });
      await service.apply(
        await service.preview(grades: input, termLabels: {'211': '历史学期'}),
      );
      expect((await service.preview(grades: input)).canImport, isFalse);
      final partial = await service.preview(
        grades: batch({
          '211': [
            {...score(88), 'recordId': 80},
          ],
          '210': [score(75)],
        }),
        partial: true,
      );
      await service.apply(partial);
      final sheets = {
        for (final entry in (await repository.read()).of<ImportedGradeSheet>())
          entry.data.termKey: entry.data,
      };
      expect(sheets.keys, unorderedEquals(['211', '210', 'unclassified']));
      expect(sheets['211']!.termLabel, '历史学期');
      expect(sheets['211']!.rows.map((row) => row['score']), ['82', '82']);
      expect(sheets['unclassified']!.rows.single['score'], '合格');
    },
  );

  test(
    'multi-term and repeat attempts are retained without ordinal updates',
    () async {
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = AcademicRepository(database);
      final service = GradeImportService(repository);
      final first = batch({
        '212': [
          score('优秀'),
          score(86),
          score(95, id: 53, name: '合成选修', adopted: false),
        ],
        '209': [score(78, credits: null)],
      });
      final plan = await service.preview(
        grades: first,
        gpa: '{"data":{"stdGpaRankDto":{"gpa":3.73}}}',
      );
      expect((await repository.read()).of<ImportedGradeSheet>(), isEmpty);
      await service.apply(plan);
      var snapshot = await repository.read();
      final sheets = snapshot
          .of<ImportedGradeSheet>()
          .map((entry) => entry.data)
          .toList();
      expect(sheets, hasLength(2));
      expect(snapshot.of<ImportedOfficialGpa>().single.data.value, 3.73);
      final rows = sheets.expand((sheet) => sheet.rows).toList();
      expect(
        rows.map((row) => row['score']),
        unorderedEquals(['优秀', '86', '95', '78']),
      );
      expect(gradeAverage(rows), (average: 86.0, used: 1, total: 4));
      expect(
        rows.singleWhere((row) => row['score'] == '78')['credits'],
        isNull,
      );
      expect(
        rows.singleWhere((row) => row['score'] == '优秀')['numeric'],
        isNull,
      );

      final reordered = await service.preview(
        grades: batch({
          '212': [
            score(86),
            score('优秀'),
            score(95, id: 53, name: '合成选修', adopted: false),
          ],
        }),
      );
      expect(reordered.canImport, isFalse);
      final ambiguous = await service.preview(
        grades: batch({
          '212': [score(92), score('优秀')],
        }),
      );
      expect(ambiguous.held, 1);
      expect(ambiguous.canImport, isFalse);
      snapshot = await repository.read();
      expect(snapshot.of<ImportedGradeSheet>().length, 2);
      expect(snapshot.of<ImportedOfficialGpa>().single.data.value, 3.73);
    },
  );
}
