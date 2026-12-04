import 'academic.dart';
import 'academic_projection.dart';
import 'local_item.dart';

const itemColors = <int, String>{
  0xff7190d1: '晴空蓝',
  0xff63a68f: '薄荷绿',
  0xffc383a7: '樱花粉',
  0xffa68bd1: '淡藤紫',
  0xffd29a58: '杏橙',
  0xff5d9ba7: '湖水青',
  0xffa1a264: '新芽绿',
  0xffb88b73: '暖砂',
};

// Slots retain the original ID mapping across upgrades. Stored colors are overrides.
const _automaticColors = [
  0xffb6ccfa,
  0xffa6dfc4,
  0xfff5bdd2,
  0xffdcc4f5,
  0xffffd3ad,
  0xffa9dde6,
  0xffbccca8,
  0xfff6e6a4,
];

int stableItemColor(String id) {
  final index = id.codeUnits.fold(
    0,
    (value, unit) => (value * 31 + unit) % _automaticColors.length,
  );
  return _automaticColors[index];
}

int? localItemColor(LocalItem item, AcademicSnapshot? snapshot) {
  if (item.kind == ItemKind.schedule) {
    return item.color ?? stableItemColor(item.id);
  }
  if (item.kind != ItemKind.todo) return null;
  final linked = snapshot?.read<CourseDetails>(item.courseId);
  if (linked == null) return null;
  return CourseProjection(snapshot!).details(linked).color ??
      stableItemColor(linked.id);
}
