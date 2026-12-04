import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/official_import.dart';
import 'package:studyflow/domain/academic_projection.dart';
import 'package:studyflow/domain/jwxt/jwxt_parser.dart';
import 'package:studyflow/domain/local_item.dart';

void main() {
  test(
    'late published room supplements the same exam and preserves personal venue',
    () async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final service = OfficialImportService(db);
      final repository = DriftLocalItemRepository(db);
      final now = DateTime(2031, 11, 29, 9);
      Future<void> refresh(String place) async {
        final plan = await service.preview(
          now: now,
          exams: RawPayload(
            body:
                '<table id=exams><tr class=unfinished><td>'
                '<div class=time>2031-11-29 18:30~20:30</div>$place'
                '<td><span>线性代数</span><span class=tag-span>期末</span></table>',
          ),
        );
        await service.apply(plan, now: now, activateCurrentTerm: false);
      }

      await refresh('<span>长安校区</span>');
      final first = (await repository.listActive()).single;
      await refresh(
        '<span>长安校区</span><span>教西C9-901</span><span data-exam-seat>12</span>',
      );
      final enriched = (await repository.listActive()).single;
      expect(enriched.id, first.id);
      expect(enriched.location, '长安校区 教西C9-901');
      await refresh('<span>长安校区</span>');
      expect(
        (await repository.listActive()).single.location,
        enriched.location,
      );

      final current = (await repository.listActive()).single;
      expect(
        await repository.update(
          LocalItem(
            id: current.id,
            kind: current.kind,
            source: current.source,
            sourceRecordId: current.sourceRecordId,
            title: current.title,
            precision: current.precision,
            completeness: current.completeness,
            civilDate: current.civilDate,
            startsAtUtcMs: current.startsAtUtcMs,
            endsAtUtcMs: current.endsAtUtcMs,
            updatedAtUtcMs: current.updatedAtUtcMs + 1,
            revision: current.revision,
            location: '考场临时入口',
          ),
        ),
        isTrue,
      );
      await refresh('<span>长安校区</span><span>教西D-106</span>');
      expect((await repository.listActive()).single.location, '考场临时入口');
    },
  );

  test('special locations preserve building when room alone is ambiguous', () {
    expect(courseDisplayLocation('工程训练中心 工程实践训练中心'), '工程实践训练中心');
    expect(
      courseDisplayLocation(
        '工程训练中心 工程实践训练中心',
        officialBuilding: '工程训练中心',
        officialRoom: '工程实践训练中心',
      ),
      '工程实践训练中心',
    );
    expect(
      courseDisplayLocation(
        '实验大楼 B502',
        officialBuilding: '实验大楼',
        officialRoom: 'B502',
      ),
      '实验大楼 B502',
    );
    expect(
      courseDisplayLocation(
        '翱翔体育馆 副馆',
        officialBuilding: '翱翔体育馆',
        officialRoom: '副馆',
      ),
      '翱翔体育馆 副馆',
    );
    expect(
      courseDisplayLocation(
        '翱翔体育馆 长安校区羽毛球场',
        officialBuilding: '翱翔体育馆',
        officialRoom: '长安校区羽毛球场',
      ),
      '长安校区羽毛球场',
    );
    expect(courseDisplayLocation('教学西楼C座 教西C9-901'), '教西C9-901');
  });
}
