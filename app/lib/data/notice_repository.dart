import 'package:drift/drift.dart';

import '../domain/business_notice.dart';
import '../domain/reminders.dart';
import 'local_database.dart';
import 'device_notice_settings.dart';

class NoticeRepository {
  const NoticeRepository(this.database);
  final StudyFlowDatabase database;

  SimpleSelectStatement<BusinessNotices, NoticeRow> _query(DateTime now) =>
      database.select(database.businessNotices)
        ..where(
          (row) => row.observedAt.isBiggerOrEqualValue(
            now.subtract(const Duration(days: 90)).millisecondsSinceEpoch,
          ),
        )
        ..orderBy([
          (row) => OrderingTerm.desc(row.observedAt),
          (row) => OrderingTerm.asc(row.id),
        ])
        ..limit(2048);

  Stream<List<BusinessNotice>> watch() =>
      _query(DateTime.now()).watch().map((rows) => rows.map(_notice).toList());

  Future<List<BusinessNotice>> list(DateTime now) async =>
      (await _query(now).get()).map(_notice).toList();

  // A past notification must not navigate to a different sitting or
  // advertise an obsolete time after the source exam changed.
  Future<void> detachExam(String id) async {
    if (database.schemaVersion < 9) return;
    await (database.update(database.businessNotices)..where(
          (row) => row.item.equals(id) & row.kind.equals(NoticeKind.exam.name),
        ))
        .write(
          const BusinessNoticesCompanion(item: Value(null), read: Value(true)),
        );
  }

  Future<void> merge(
    Iterable<BusinessNotice> input,
    DateTime now, {
    bool remote = false,
  }) => database.transaction(() async {
    final before = await list(now);
    final target = retainedNotices([...before, ...input], now);
    final old = {for (final entry in before) entry.id: entry};
    if (remote) {
      final store = DeviceNoticeSettings(database);
      final origins = await store.read(_deliveryOriginsKey);
      final received = await store.read(_receivedKey);
      await store.write(_deliveryOriginsKey, {
        for (final entry in target)
          if (!old.containsKey(entry.id) ||
              origins.containsKey(entry.id) ||
              received.containsKey(entry.id))
            entry.id: true,
      });
    }
    await database.batch((batch) {
      for (final entry in target) {
        final previous = old.remove(entry.id);
        if (previous?.observedAt == entry.observedAt &&
            previous?.read == entry.read &&
            previous?.title == entry.title &&
            previous?.day == entry.day &&
            previous?.item == entry.item) {
          continue;
        }
        batch.insert(
          database.businessNotices,
          NoticeRow(
            id: entry.id,
            kind: entry.kind.name,
            title: entry.title,
            observedAt: entry.observedAt,
            day: entry.day,
            item: entry.item,
            read: entry.read,
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
      if (old.isNotEmpty) {
        batch.deleteWhere(
          database.businessNotices,
          (row) => row.id.isIn(old.keys),
        );
      }
    });
  });

  static const _receivedKey = 'remote-business-notices';
  static const _deliveryOriginsKey = 'remote-notice-delivery';
  static const _receiptKey = 'scheduled-notice-receipts';

  /// The system already delivered these notifications. Store the delivery
  /// filter and the visible history atomically. New receipt categories stay on
  /// this device. Only Android's existing todo and course milestones may sync.
  Future<void> recordReminders(
    Iterable<BusinessNotice> receipts,
    DateTime now, {
    Set<String> shared = const {},
  }) => database.transaction(() async {
    final settings = DeviceNoticeSettings(database);
    final flags = await settings.read(_receiptKey);
    final before = (await list(now)).map((e) => e.id).toSet();
    for (final receipt in receipts) {
      flags.putIfAbsent(
        receipt.id,
        () => !shared.contains(receipt.id) && !before.contains(receipt.id),
      );
    }
    // A synchronized receipt with this legacy id may already exist. Keep
    // its read state and original title unchanged.
    await merge(receipts.where((receipt) => !before.contains(receipt.id)), now);
    final retained = (await list(now)).map((e) => e.id).toSet();
    flags.removeWhere((id, _) => !retained.contains(id));
    await settings.write(_receiptKey, flags);
  });

  Future<List<BusinessNotice>> listForDelivery(
    DateTime now,
    ReminderRules rules,
  ) => database.transaction(() async {
    final settings = DeviceNoticeSettings(database);
    final origins = await settings.read(_deliveryOriginsKey);
    final received = await settings.read(_receivedKey);
    final receipts = await settings.read(_receiptKey);
    return (await list(now)).where((entry) {
      // Synced scheduled todo receipts are history, never another alarm.
      // Only the current local plan knows whether this occurrence is active.
      if (entry.kind == NoticeKind.todo && entry.item != null) return false;
      if (receipts.containsKey(entry.id)) return false;
      final remote =
          origins.containsKey(entry.id) || received.containsKey(entry.id);
      return rules.permitsNotice(entry.kind, remote: remote) &&
          (remote ||
              !rules.mutedCourseChanges.any((change) => change.matches(entry)));
    }).toList();
  });

  Future<List<BusinessNotice>> listShared(DateTime now) async {
    return database.transaction(() async {
      final settings = DeviceNoticeSettings(database);
      final local = await settings.read(_receivedKey);
      final receipts = await settings.read(_receiptKey);
      return (await list(now))
          .where(
            (entry) =>
                !local.containsKey(entry.id) && receipts[entry.id] != true,
          )
          .toList();
    });
  }

  Future<void> mergeReceived(Iterable<BusinessNotice> input, DateTime now) =>
      database.transaction(() async {
        final entries = input.toList();
        if (entries.isEmpty) return;
        final settings = DeviceNoticeSettings(database);
        final local = await settings.read(_receivedKey);
        final previouslyRecorded = (await list(
          now,
        )).map((entry) => entry.id).toSet();
        for (final entry in entries) {
          if (!previouslyRecorded.contains(entry.id)) local[entry.id] = true;
        }
        await merge(entries, now);
        final retained = (await list(now)).map((entry) => entry.id).toSet();
        local.removeWhere((id, _) => !retained.contains(id));
        await settings.write(_receivedKey, local);
      });

  Future<void> prune(DateTime now) async {
    final table = database.businessNotices;
    final cutoff = now
        .subtract(const Duration(days: 90))
        .millisecondsSinceEpoch;
    final expired =
        await (database.selectOnly(table)
              ..addColumns([table.id])
              ..where(table.observedAt.isSmallerThanValue(cutoff))
              ..limit(1))
            .get();
    if (expired.isEmpty) return;
    await (database.delete(
      table,
    )..where((row) => row.observedAt.isSmallerThanValue(cutoff))).go();
  }

  Future<int> markRead([String? id]) {
    final statement = database.update(database.businessNotices)
      ..where(
        (row) =>
            row.read.equals(false) &
            (id == null ? const Constant(true) : row.id.equals(id)),
      );
    return statement.write(const BusinessNoticesCompanion(read: Value(true)));
  }

  static BusinessNotice _notice(NoticeRow row) => BusinessNotice(
    id: row.id,
    kind: NoticeKind.values.byName(row.kind),
    title: row.title,
    observedAt: row.observedAt,
    day: row.day,
    item: row.item,
    read: row.read,
  );
}
