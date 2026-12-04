import 'jwxt/src/core/text.dart';

final _campusPrefix = RegExp(r'^(?:长安校区|友谊校区)\s+');
final _teachingRoom = RegExp(
  r'^教学([东西南北])楼([A-Za-z])座\s+(教\1\2\d*[-－—–]\d{2,5}[A-Za-z]?)$',
  caseSensitive: false,
);
final _standaloneFacility = RegExp(
  r'^.{2,}(?:实践训练中心|训练中心|实验大楼|实验楼|体育场|体育馆|球场|场地)$',
);
final _genericFacility = RegExp(r'^(?:主馆|副馆|北馆|南馆|篮球场|排球场|羽毛球场|网球场)$');
final _bareNumber = RegExp(r'^[-－—–]\s*\d+[A-Za-z]?$');

final _repeatedAnnex = RegExp(
  r'^(.{2,}体育馆)[（(](副馆|辅馆)[）)]\s*([A-Za-z]\d{3,5})\s*\1(?:副馆|辅馆)(?:篮球|排球|羽毛球|网球)(?:场地|场)$',
);

/// Produces display text from a stored venue without changing its original text
/// or the structured fields used by imports and stable record IDs.
String? courseDisplayLocation(
  String? full, {
  String? officialRoom,
  String? officialBuilding,
}) {
  final room = nullIfBlank(officialRoom);
  final building = nullIfBlank(officialBuilding);
  final stored = nullIfBlank(full);
  final text =
      stored ??
      (room == null || room == building
          ? building
          : building == null
          ? room
          : '$building $room');
  if (text == null) return null;
  if (_bareNumber.hasMatch(text)) {
    return building == null ? null : '$building $text';
  }
  if (room != null &&
      (text == room || text == '$building $room') &&
      _standaloneFacility.hasMatch(room) &&
      !_genericFacility.hasMatch(room)) {
    return room;
  }
  final withoutCampus = text.replaceFirst(_campusPrefix, '');
  final annex = _repeatedAnnex.firstMatch(withoutCampus);
  if (annex != null) return '${annex[1]}${annex[2]} ${annex[3]}';
  final teachingRoom = _teachingRoom.firstMatch(withoutCampus)?[3];
  if (teachingRoom != null) return teachingRoom;
  final parts = withoutCampus.split(' ');
  if (parts.length != 2) return text;
  final (prefix, suffix) = (parts.first, parts.last);
  if (prefix == suffix ||
      prefix == '工程训练中心' && suffix == '工程实践训练中心' ||
      prefix.endsWith('大楼') && suffix.startsWith(prefix) && suffix != prefix) {
    return suffix;
  }
  return text;
}
