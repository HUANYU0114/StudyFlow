import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/domain/location_display.dart';

void main() {
  test('duplicated sports hall and venue description keep the room code', () {
    expect(courseDisplayLocation('翱翔体育馆（副馆）C0201翱翔体育馆辅馆排球场地'), '翱翔体育馆副馆 C0201');
    expect(courseDisplayLocation('翱翔体育馆（副馆）C0201综合训练场'), '翱翔体育馆（副馆）C0201综合训练场');
  });

  test(
    'venue display removes redundant fields and keeps usable room identifiers',
    () {
      const examples = {
        '长安校区 教学西楼D座 教西D-908': '教西D-908',
        '长安校区 教学西楼C座 教西C9-901': '教西C9-901',
        '实验大楼 实验大楼B501': '实验大楼B501',
        '工程训练中心 工程实践训练中心': '工程实践训练中心',
        '长安校区 教学西楼D座 104': '长安校区 教学西楼D座 104',
        '友谊校区 体育馆 篮球场': '友谊校区 体育馆 篮球场',
        '教学西楼D座 教西C9-901': '教学西楼D座 教西C9-901',
      };
      for (final example in examples.entries) {
        expect(courseDisplayLocation(example.key), example.value);
      }
      expect(
        courseDisplayLocation(
          null,
          officialBuilding: '教学西楼D座',
          officialRoom: '教西D-908',
        ),
        '教西D-908',
      );
    },
  );
}
