import 'package:drift/drift.dart';

import '../domain/item_timing.dart';
import '../domain/local_item.dart';
import '../domain/widget_projection.dart';
import 'academic_repository.dart';
import 'local_database.dart';
import 'local_repositories.dart';

class WidgetData {
  const WidgetData(this.db);
  final StudyFlowDatabase db;

  Future<WidgetFeed> snapshot(DateTime now) => db.transaction(() async {
    return WidgetProjection.buildFeed(
      now: now,
      items: await DriftLocalItemRepository(db).listActive(),
      academic: await AcademicRepository(db).read(),
    );
  });

  // Receipts are local transport metadata. Business changes continue through
  // the normal todo repository and are discovered by the existing sync log.
  Future<({String status, int? revision})> complete({
    required String actionId,
    required String itemId,
    required String? occurrence,
    required bool desired,
    required int expectedRevision,
    String? afterActionId,
    int? requestedAt,
    required DateTime now,
  }) => db.transaction(() async {
    await db.customStatement(
      'CREATE TABLE IF NOT EXISTS widget_action_receipts ('
      'id TEXT PRIMARY KEY, item TEXT NOT NULL, occurrence TEXT,'
      'desired INTEGER NOT NULL, revision INTEGER NOT NULL, at INTEGER NOT NULL)',
    );
    final prior = await db
        .customSelect(
          'SELECT item, occurrence, desired, revision FROM widget_action_receipts WHERE id=?',
          variables: [Variable(actionId)],
        )
        .getSingleOrNull();
    if (prior != null) {
      final matches =
          prior.read<String>('item') == itemId &&
          prior.readNullable<String>('occurrence') == occurrence &&
          prior.read<int>('desired') == (desired ? 1 : 0);
      return (
        status: matches ? 'duplicate' : 'rejected',
        revision: matches ? prior.read<int>('revision') : null,
      );
    }
    final nowMs = now.millisecondsSinceEpoch;
    if (requestedAt != null &&
        (requestedAt < nowMs - const Duration(days: 14).inMilliseconds ||
            requestedAt > nowMs + const Duration(minutes: 5).inMilliseconds)) {
      return (status: 'rejected', revision: null);
    }
    var expected = expectedRevision;
    if (afterActionId != null) {
      final before = await db
          .customSelect(
            'SELECT item, occurrence, revision FROM widget_action_receipts WHERE id=?',
            variables: [Variable(afterActionId)],
          )
          .getSingleOrNull();
      if (before == null) return (status: 'stale', revision: null);
      if (before.read<String>('item') != itemId ||
          before.readNullable<String>('occurrence') != occurrence) {
        return (status: 'rejected', revision: null);
      }
      expected = before.read<int>('revision');
    }
    final repository = DriftLocalItemRepository(db);
    final item = (await repository.listActive())
        .where((item) => item.id == itemId)
        .firstOrNull;
    if (item == null ||
        item.kind != ItemKind.todo ||
        (item.repeat == null) != (occurrence == null) ||
        !canCompleteTodo(item, occurrence)) {
      return (status: 'rejected', revision: item?.revision);
    }
    if (item.revision != expected) {
      return (status: 'stale', revision: item.revision);
    }
    final at = now.millisecondsSinceEpoch;
    if (!await repository.setTodoCompletion(itemId, occurrence, desired, at)) {
      return (status: 'rejected', revision: item.revision);
    }
    final changed = item.completions.containsKey(occurrence ?? '') != desired;
    final revision = item.revision + (changed ? 1 : 0);
    await db.customStatement(
      'INSERT INTO widget_action_receipts VALUES (?,?,?,?,?,?)',
      [actionId, itemId, occurrence, desired ? 1 : 0, revision, at],
    );
    await db.customStatement(
      'DELETE FROM widget_action_receipts WHERE at < ?',
      [at - const Duration(days: 14).inMilliseconds],
    );
    return (status: 'applied', revision: revision);
  });
}
