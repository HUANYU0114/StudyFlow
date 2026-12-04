import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/data/device_notice_settings.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/sync/business_backup.dart';
import 'package:studyflow/domain/local_item.dart';

LocalItem task(String title) => LocalItem(
  id: 'task',
  kind: ItemKind.todo,
  source: ItemSource.manual,
  title: title,
  precision: TimePrecision.unknown,
  completeness: DataCompleteness.complete,
  updatedAtUtcMs: 1,
);

void main() {
  test('business restore rechecks preview and backs up current data', () async {
    final source = StudyFlowDatabase(NativeDatabase.memory());
    final target = StudyFlowDatabase(NativeDatabase.memory());
    final directory = await Directory.systemTemp.createTemp('sf-backup-test-');
    addTearDown(source.close);
    addTearDown(target.close);
    addTearDown(() => directory.delete(recursive: true));
    final sourceItems = DriftLocalItemRepository(source);
    final targetItems = DriftLocalItemRepository(target);
    final sourceBackup = BusinessBackup(source, () async => directory.path);
    final targetBackup = BusinessBackup(target, () async => directory.path);

    await sourceItems.add(task('备份待办'));
    await DeviceNoticeSettings(
      source,
    ).write('test-device', {'onlyLocal': true});
    final exported = await sourceBackup.record(await sourceBackup.snapshot());
    expect(await exported.readAsString(), isNot(contains('onlyLocal')));
    final records = await targetBackup.read(exported);
    final planned = await targetBackup.preview(records);
    expect(planned.create, 1);
    await targetItems.add(task('本机待办'));
    await expectLater(
      targetBackup.restore(records, approved: planned),
      throwsFormatException,
    );

    final approved = await targetBackup.preview(records);
    expect(approved.replace, 1);
    expect(await targetBackup.restore(records, approved: approved), 1);
    expect((await targetItems.listActive()).single.title, '备份待办');
    final protection = (await targetBackup.history()).singleWhere(
      (file) => file.path.contains('before-restore'),
    );
    final saved = (await targetBackup.read(protection)).single;
    expect(saved.fields['title'], '本机待办');
    expect((await targetBackup.preview(records)).unchanged, 1);
  });
}
