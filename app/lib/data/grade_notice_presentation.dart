import 'dart:convert';

import '../domain/academic.dart';
import '../domain/business_notice.dart';
import 'academic_repository.dart';
import 'device_notice_settings.dart';
import 'local_database.dart';

class GradeNoticePresentation {
  const GradeNoticePresentation(this.database);
  final StudyFlowDatabase database;
  static const _key = 'grade-notice-presentation';
  DeviceNoticeSettings get _settings => DeviceNoticeSettings(database);

  Future<bool> revealScores() async =>
      (await _settings.read(_key))['reveal'] == true;
  Future<void> setReveal(bool value) =>
      _settings.write(_key, {'reveal': value});

  Future<Map<String, String>> titles(Iterable<BusinessNotice> notices) async {
    final grades = notices.where(
      (notice) => notice.kind == NoticeKind.grades && notice.item != null,
    );
    if (grades.isEmpty || !await revealScores()) return {};
    final snapshot = await AcademicRepository(database).read();
    final scores = <String, String>{};
    for (final sheet in snapshot.of<ImportedGradeSheet>()) {
      for (final row in sheet.data.rows) {
        final score = row['score'] ?? row['numeric'];
        if (score is! String && score is! num) continue;
        final text = score.toString().trim();
        if (text.isEmpty ||
            text.length > 24 ||
            text.contains(RegExp(r'[\r\n]'))) {
          continue;
        }
        final key = jsonEncode([
          sheet.data.termKey,
          jsonEncode([row['key'], row['attemptId']]),
        ]);
        scores[key] = text;
      }
    }
    return {
      for (final notice in grades)
        if (scores[notice.item] case final score?)
          notice.id: '${notice.title} · 当前成绩 $score',
    };
  }
}
