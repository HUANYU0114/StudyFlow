import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import '../domain/academic.dart';
import '../domain/academic_projection.dart';
import '../domain/ai_candidate.dart';
import '../domain/demo_identity.dart';
import '../domain/item_timing.dart';
import '../domain/local_item.dart';
import '../integrations/ai_provider.dart';
import 'academic_repository.dart';
import 'local_database.dart';
import 'local_repositories.dart';

class AiSelection {
  const AiSelection(this.candidate, {this.target, this.term, this.course});
  final AiCandidate candidate;
  final String? target;
  final String? term;
  final String? course;
}

typedef AiMatch = ({String id, String label});

class AiImportWorkspace {
  AiImportWorkspace(
    this.snapshot,
    this.items,
    this.context, [
    this.aliases = const {},
  ]);
  final Map<String, List<String>> aliases;
  final AcademicSnapshot snapshot;
  final List<LocalItem> items;
  final AiContext context;

  List<LocalItem> recall(String material, {bool images = false}) {
    final text = _normalize(material);
    final dates = _mentionedDates(text);
    final ranked = <({LocalItem item, int score})>[];
    for (final item in items) {
      if (isDemoRecord(item.id)) continue;
      final names = [item.title, ...?aliases[item.id]];
      final kindHint = switch (item.kind) {
        ItemKind.exam => RegExp(r'考试|四级|六级|cet|考场').hasMatch(text),
        ItemKind.todo => RegExp(r'待办|提交|截止|交表').hasMatch(text),
        ItemKind.schedule => RegExp(r'日程|活动|会议|预约').hasMatch(text),
      };
      var score = kindHint ? 2 : 0;
      for (final name in names.map(_normalize)) {
        if (name.length > 1 && text.contains(name)) score += 12;
        if (_cet(text) && _cet(name)) score += 10;
        final label = Set.of(name.runes);
        if (label.length >= 4 &&
            label.where(text.runes.contains).length * 4 >= label.length * 3) {
          score += 3;
        }
      }
      if (dates.contains(item.civilDate)) score += 5;
      if (score > 0 || images || _changeIntent(text) != null) {
        ranked.add((item: item, score: score));
      }
    }
    ranked.sort((a, b) {
      final score = b.score.compareTo(a.score);
      if (score != 0) return score;
      return b.item.updatedAtUtcMs.compareTo(a.item.updatedAtUtcMs);
    });
    return ranked.take(8).map((row) => row.item).toList();
  }

  Map<String, Object?> matchingContext(String token, LocalItem item) => {
    'ref': token,
    'kind': item.kind.name,
    'title': _shortTitle(item.title),
    'date': item.civilDate,
    'start': item.startsAtUtcMs == null
        ? null
        : aiClock(localInstant(item.startsAtUtcMs!)),
    'end': item.endsAtUtcMs == null
        ? null
        : aiClock(localInstant(item.endsAtUtcMs!)),
    'aliases': [
      for (final name in aliases[item.id] ?? const <String>[])
        _shortTitle(name),
    ],
  };

  AiSelection propose(
    AiCandidate initial,
    Map<String, LocalItem> offered, {
    required String intent,
    String? term,
  }) {
    final kind = _localKind(initial.kind);
    if (kind == null) return AiSelection(initial, term: term);
    final add = RegExp(
      r'^(请|帮我|请帮我)?(新增|添加|新建|再(?:新)?增|另(?:建|加)|再建|再创建)',
    ).hasMatch(intent.trim());
    final actionHint = _changeIntent(intent);
    final changesDate =
        initial.action == AiAction.update || actionHint == AiAction.update;
    final priorDate = context.resolve(initial['previousDate']);
    final newDate = context.resolve(initial['date']);
    final title = initial['title'] ?? '';
    bool matchesTitle(LocalItem item) => [item.title, ...?aliases[item.id]].any(
      (name) =>
          _normalize(name) == _normalize(title) || _relatedCet(name, title),
    );
    bool allowed(LocalItem item) =>
        item.kind == kind &&
        !isDemoRecord(item.id) &&
        (priorDate == null || priorDate == item.civilDate);
    final relevant = items
        .where(
          (item) =>
              allowed(item) &&
              matchesTitle(item) &&
              (priorDate != null ||
                  newDate == null ||
                  item.civilDate == null ||
                  newDate == item.civilDate ||
                  changesDate),
        )
        .toList();
    var action = add ? AiAction.add : actionHint ?? initial.action;
    final ambiguity =
        relevant.length > 1 &&
        (priorDate != null || newDate == null || changesDate);

    var target = add ? null : offered[initial.match];
    if (target != null &&
        (!allowed(target) ||
            (title.isNotEmpty && !matchesTitle(target)) ||
            ambiguity ||
            (action == AiAction.supplement &&
                priorDate == null &&
                newDate != null &&
                target.civilDate != null &&
                target.civilDate != newDate) ||
            (relevant.length > 1 &&
                priorDate == null &&
                (newDate == null ||
                    changesDate ||
                    relevant
                            .where((item) => item.civilDate == newDate)
                            .length !=
                        1)))) {
      target = null;
    }
    if (!add && action == AiAction.add) {
      final same = relevant
          .where((item) => newDate != null && item.civilDate == newDate)
          .toList();
      if (same.isNotEmpty || (relevant.isNotEmpty && newDate == null)) {
        final sameClock = same
            .where(
              (item) =>
                  item.startsAtUtcMs != null &&
                  aiClock(localInstant(item.startsAtUtcMs!)) ==
                      initial['start'],
            )
            .toList();
        if (same.isEmpty ||
            initial['start'] == null ||
            sameClock.isNotEmpty ||
            same.any((item) => item.startsAtUtcMs == null)) {
          action = AiAction.supplement;
          target =
              sameClock.singleOrNull ??
              (same.isNotEmpty ? same.singleOrNull : relevant.singleOrNull);
        }
      }
    } else if (!add &&
        initial.match == null &&
        target == null &&
        relevant.length == 1) {
      target = relevant.single;
    }
    final candidate = AiCandidate(
      initial.kind,
      action,
      initial.fields,
      evidence: initial.evidence,
      reviewReason:
          initial.reviewReason ??
          (action == AiAction.cancel && !RegExp('取消|删除|作废|撤销').hasMatch(intent)
              ? '没有明确的取消指令，请编辑后确认操作。'
              : action != initial.action && (add || actionHint != null)
              ? '操作与原文不一致，请编辑并确认是新增还是变更。'
              : null),
      uncertain: initial.uncertain,
      clear: action == AiAction.update ? initial.clear : const [],
    );
    return AiSelection(
      candidate,
      target: action == AiAction.add ? null : target?.id,
      term: term,
    );
  }

  List<({String field, String before, String after})> differences(
    AiSelection entry,
  ) {
    if (_localKind(entry.candidate.kind) == null || entry.target == null) {
      return [];
    }
    try {
      final old = _previous(entry);
      if (old == null || entry.candidate.action == AiAction.cancel) return [];
      final next = _item(entry, old);
      String show(Object? value) => value?.toString() ?? '未填写';
      String? instant(int? value) => value == null
          ? null
          : '${civilKey(civilDay(localInstant(value)))} ${aiClock(localInstant(value))}';
      return [
        for (final (key, before, after) in <(String, Object?, Object?)>[
          ('title', old.title, next.title),
          ('date', old.civilDate, next.civilDate),
          ('start', instant(old.startsAtUtcMs), instant(next.startsAtUtcMs)),
          ('end', instant(old.endsAtUtcMs), instant(next.endsAtUtcMs)),
          ('lastDate', old.endCivilDate, next.endCivilDate),
          ('location', old.location, next.location),
          ('notes', old.notes, next.notes),
          ('repeat', old.repeat?.name, next.repeat?.name),
          ('until', old.repeatUntil, next.repeatUntil),
          ('allDay', old.allDay, next.allDay),
        ])
          if (before != after)
            (field: aiFields[key]!, before: show(before), after: show(after)),
      ];
    } on AiFailure {
      return [];
    }
  }

  Iterable<AcademicRecord<AcademicTerm>> get terms =>
      snapshot.of<AcademicTerm>().where((record) => !isDemoRecord(record.id));

  Iterable<AiMatch> courses(String? term) sync* {
    if (term == null) return;
    for (final record in CourseProjection(snapshot).catalog(term)) {
      if (isDemoRecord(record.id)) continue;
      yield (
        id: record.id,
        label: [
          record.data.name,
          record.data.code,
          record.data.teacher,
        ].nonNulls.join(' · '),
      );
    }
  }

  Iterable<AiMatch> targets(AiSelection selection) sync* {
    final c = selection.candidate;
    if (c.kind == AiKind.adjustment) {
      final original = context.resolve(c['date']);
      final term = snapshot.read<AcademicTerm>(selection.term);
      if (original == null || term == null || selection.course == null) return;
      final date = parseCivilDay(original);
      for (final row in snapshot.of<CoursePattern>(
        parentId: selection.course,
      )) {
        if (!row.data.dates(term.data).contains(date)) continue;
        final time = row.data.time;
        final label = switch (time.kind) {
          LessonTimeKind.clock =>
            '${aiClock(aiWall(original, time.first!))}–${time.last == 1440 ? '24:00' : aiClock(aiWall(original, time.last!))}',
          LessonTimeKind.periods => '第 ${time.first}–${time.last} 节',
          LessonTimeKind.unknown => '时刻未知',
        };
        yield (
          id: row.id,
          label: [original, label, row.data.location].nonNulls.join(' · '),
        );
      }
      return;
    }
    if (c.action == AiAction.add) return;
    final kind = _localKind(c.kind);
    if (kind == null) {
      if (c.kind == AiKind.term && c.action == AiAction.update) {
        for (final term in terms) {
          yield (
            id: term.id,
            label:
                '${civilKey(term.data.dates.first)} – ${civilKey(term.data.dates.last)}',
          );
        }
      }
      if (c.kind == AiKind.course && c.action == AiAction.update) {
        yield* courses(selection.term);
      }
      final type = switch (c.kind) {
        AiKind.mark => AcademicKind.mark,
        AiKind.rule => AcademicKind.schoolRule,
        AiKind.bells => AcademicKind.bells,
        _ => null,
      };
      if (type != null && selection.term != null) {
        for (final row in snapshot.records.values) {
          if (row.data.kind == type &&
              row.termId == selection.term &&
              row.deletedAt == null &&
              row.source == ItemSource.manual &&
              !isDemoRecord(row.id)) {
            yield (id: row.id, label: academicSummary(row.data));
          }
        }
      }
      return;
    }
    final oldDate = context.resolve(c['previousDate']);
    for (final row in items) {
      if (row.kind != kind ||
          isDemoRecord(row.id) ||
          (oldDate != null && row.civilDate != oldDate)) {
        continue;
      }
      yield (id: row.id, label: describeItem(row));
    }
  }

  /// Blocking errors use the same validators as writes. Overlaps and
  /// duplicate warnings are advisory and never authorize a write.
  String? problem(AiSelection selection) {
    final c = selection.candidate;
    if (c.fields.keys.any((key) => !aiKindFields[c.kind]!.contains(key)) ||
        c.clear.any(
          (key) =>
              c.action != AiAction.update ||
              !aiClearable.contains(key) ||
              !aiKindFields[c.kind]!.contains(key) ||
              c.fields.containsKey(key),
        )) {
      return '字段与操作或事项类型不符，请重新核对。';
    }
    if (c.reviewReason != null) return c.reviewReason;
    if (c.uncertain.isNotEmpty) {
      final fields = c.uncertain.map((name) => aiFields[name]).join('、');
      return '请编辑并核对$fields。没有依据的可选内容可留空。';
    }
    if (c.kind == AiKind.task) return '请先计算并选择一个空闲时段。';
    if (c.action != AiAction.cancel && c.fields.isEmpty && c.clear.isEmpty) {
      return c.action == AiAction.add
          ? '只有新增指令，缺少事项内容。请编辑并补充名称或日期等信息。'
          : '缺少变更内容。请编辑并填写要补充或修改的字段。';
    }
    if (c.action == AiAction.add &&
        _localKind(c.kind) != null &&
        selection.target != null) {
      return '新增不能指定原事项。请重新选择操作。';
    }
    try {
      if (_localKind(c.kind) != null) {
        final previous = _previous(selection);
        if (c.action != AiAction.cancel) _item(selection, previous);
      } else {
        _academic(selection);
      }
      return null;
    } on AiFailure catch (e) {
      return e.message;
    } on ArgumentError {
      return '日期或节次不符合所选学期，请编辑后重试。';
    } on FormatException {
      return '请核对日期和节次格式。';
    }
  }

  List<String> warnings(AiSelection selection, Iterable<AiSelection> other) {
    try {
      final c = selection.candidate;
      if (c.kind == AiKind.task) return const ['请先计算并选择一个空闲区间。'];
      if (_localKind(c.kind) == null) {
        _academic(selection);
        return const [];
      }
      final previous = _previous(selection);
      if (c.action == AiAction.cancel) return [];
      final item = _item(selection, previous);
      final combined = [
        for (final row in items)
          if (row.id != previous?.id && !isDemoRecord(row.id)) row,
        for (final candidate in other) ?_draftForConflict(candidate),
      ];
      final warnings = <String>[
        if (combined.any((row) => _duplicate(row, item))) '已存在同类同名且时间相同的事项。',
      ];
      if (item.kind == ItemKind.todo || item.civilDate == null) return warnings;
      final first = parseCivilDay(item.civilDate!);
      final finish = item.endsAtUtcMs == null
          ? item.endCivilDate == null
                ? first
                : parseCivilDay(item.endCivilDate!)
          : civilDay(localInstant(item.endsAtUtcMs!));
      final semesterEnd = context.term?.dates.last;
      final upper = shiftDay(first, 366);
      var last = finish;
      if (item.repeat != null) {
        final cutoff = item.repeatUntil == null
            ? semesterEnd ?? shiftDay(first, 30)
            : parseCivilDay(item.repeatUntil!);
        if (cutoff.isAfter(last)) {
          final span = finish.difference(first).inDays;
          final expanded = shiftDay(cutoff, span);
          last = expanded.isAfter(upper) ? upper : expanded;
        }
        warnings.add('重复事项冲突核对至 ${civilKey(last)}。');
      }
      final range = DayRange(first, last);
      final own = CalendarQuery(snapshot, [
        item,
      ]).query(range, includeCourses: false);
      final existing = CalendarQuery(snapshot, combined)
          .query(range)
          .where(
            (entry) =>
                !entry.cancelled && !isDemoRecord(entry.lesson?.courseId),
          );
      final conflicts = <String>{};
      final uncertain = <String>{};
      for (final occ in own) {
        if (occ.start == null || occ.end == null) continue;
        final window = TimeInterval(occ.start!, occ.end!);
        for (final entry in existing) {
          if (entry.start != null && entry.end != null) {
            if (entry.start!.isBefore(window.end) &&
                entry.end!.isAfter(window.start)) {
              conflicts.add(entry.title);
            }
          } else if (entry.days!.overlaps(occ.days!)) {
            uncertain.add(entry.title);
          }
        }
      }
      if (conflicts.isNotEmpty) {
        warnings.add('时间冲突：${conflicts.take(5).join('、')}');
      }
      if (uncertain.isNotEmpty) {
        warnings.add('时段不完整，可能冲突：${uncertain.take(5).join('、')}');
      }
      return warnings;
    } on AiFailure catch (failure) {
      return [failure.message];
    }
  }

  AiCandidate? _scheduled(AiCandidate task, TimeInterval slot) =>
      AiCandidate(AiKind.schedule, AiAction.add, {
        'title': _required(task['title'], '名称'),
        'date': civilKey(civilDay(slot.start)),
        'start': aiClock(slot.start),
        'end': aiClock(slot.end),
        if (civilDay(slot.start) != civilDay(slot.end))
          'lastDate': civilKey(civilDay(slot.end)),
        'notes': ?task['notes'],
        'location': ?task['location'],
      }, evidence: task.evidence);

  List<AiCandidate> slots(AiCandidate task, Iterable<AiSelection> other) {
    final first = parseCivilDay(_required(task.date('date', context), '日期'));
    final last = parseCivilDay(
      task.date('lastDate', context) ?? civilKey(first),
    );
    final duration = int.tryParse(task['duration'] ?? '');
    final start = aiMinute(task['start']);
    final end = aiMinute(task['end'], allowDayEnd: true);
    if (last.isBefore(first) ||
        last.difference(first).inDays > 30 ||
        duration == null ||
        duration < 1 ||
        start == null ||
        end == null ||
        end - start < duration) {
      throw const AiFailure('请填写 31 天内的日期范围、每日起止时刻及所需分钟数。');
    }
    final calendar = CalendarQuery(snapshot, [
      ...items.where((item) => !isDemoRecord(item.id)),
      for (final entry in other) ?_draftForConflict(entry),
    ]);
    final recorded = calendar
        .query(DayRange(first, last))
        .where((e) => !e.cancelled && !isDemoRecord(e.lesson?.courseId));
    final slots = <AiCandidate>[];
    for (final day in DayRange(first, last).days) {
      final date = civilKey(day);
      var from = aiWall(date, start);
      final until = aiWall(date, end);
      if (from.isBefore(context.now)) {
        from = context.now.add(const Duration(minutes: 1));
        from = DateTime(
          from.year,
          from.month,
          from.day,
          from.hour,
          from.minute,
        );
      }
      if (!until.isAfter(from)) continue;
      final available = measureAvailability(
        TimeInterval(from, until),
        recorded,
      );
      for (final free in available.free) {
        final finish = free.start.add(Duration(minutes: duration));
        if (!finish.isAfter(free.end)) {
          slots.add(_scheduled(task, TimeInterval(free.start, finish))!);
          if (slots.length == 20) return slots;
        }
      }
    }
    return slots;
  }

  LocalItem? _draftForConflict(AiSelection entry) {
    if (_localKind(entry.candidate.kind) == null ||
        entry.candidate.action == AiAction.cancel) {
      return null;
    }
    try {
      return _item(entry, _previous(entry));
    } on AiFailure {
      return null;
    }
  }

  LocalItem? _previous(AiSelection selection) {
    if (selection.candidate.action == AiAction.add) return null;
    if (!targets(selection).any((match) => match.id == selection.target)) {
      throw const AiFailure('请选择一条原事项。');
    }
    return items.firstWhere((row) => row.id == selection.target);
  }

  LocalItem _item(
    AiSelection selection,
    LocalItem? old, {
    DateTime? at,
    String? freshId,
  }) {
    var c = selection.candidate;
    if (c['start'] == '24:00' || c['end'] == '24:00') {
      final day = c.date('date', context) ?? old?.civilDate;
      if (day == null) throw const AiFailure('24:00 需要日期才能换算为次日零点。');
      c = AiCandidate(c.kind, c.action, {
        ...c.fields,
        'date': day,
        if (c['lastDate'] != null) 'lastDate': c.date('lastDate', context)!,
      }, clear: c.clear);
    }
    if (c['duration'] != null) {
      final prior = old?.startsAtUtcMs;
      final date = c.date('date', context) ?? old?.civilDate;
      if (date == null ||
          c['start'] == null && prior == null ||
          c.clear.any({'start', 'end', 'lastDate'}.contains)) {
        throw const AiFailure('请确认时长对应的日期和开始时刻。');
      }
      c = AiCandidate(c.kind, c.action, {
        ...c.fields,
        'date': date,
        'start': c['start'] ?? aiClock(localInstant(prior!)),
      }, clear: c.clear);
      if (c['duration'] != null) {
        throw const AiFailure('请确认时长为1至10080分钟，或仅保留明确的结束时刻。');
      }
    }
    if (old != null && c.action == AiAction.supplement) {
      final prevented = {
        'date': old.civilDate,
        'start': old.startsAtUtcMs == null
            ? null
            : aiClock(localInstant(old.startsAtUtcMs!)),
        'end': old.endsAtUtcMs == null
            ? null
            : aiClock(localInstant(old.endsAtUtcMs!)),
        'lastDate': old.endCivilDate,
        'location': old.location,
        'notes': old.notes,
        'repeat': old.repeat?.name,
        'until': old.repeatUntil,
        'allDay': old.allDay ? 'true' : null,
      };
      if (prevented.entries.any(
        (pair) =>
            pair.value != null &&
            c[pair.key] != null &&
            c[pair.key] != pair.value,
      )) {
        throw const AiFailure('补充内容与已有值冲突。请核对差异后改选修改。');
      }
    }
    if (old == null && c.clear.isNotEmpty) {
      throw const AiFailure('清空字段需要明确原事项。');
    }
    final kind = _localKind(c.kind)!;
    final requestedTitle = c['title'];
    for (final key in ['start', 'end']) {
      try {
        aiMinute(c[key]);
      } on AiFailure {
        final label = kind == ItemKind.todo ? '截止时刻' : aiFields[key]!;
        throw AiFailure('请用 24 小时制填写$label，例如 08:30。');
      }
    }
    final obsoleteTitle =
        old != null &&
        requestedTitle != null &&
        c.action == AiAction.supplement &&
        ((aliases[old.id]?.any(
                  (title) => _normalize(title) == _normalize(requestedTitle),
                ) ??
                false) ||
            (_cet(old.title) &&
                !old.title.contains('四六级') &&
                requestedTitle.contains('四六级')));
    final title = _required(
      obsoleteTitle ? old.title : requestedTitle ?? old?.title,
      '名称',
    );
    final date = c.date('date', context) ?? old?.civilDate;
    final changesTime =
        c['date'] != null ||
        c['start'] != null ||
        c['end'] != null ||
        c['lastDate'] != null ||
        c['allDay'] != null ||
        c.clear.any({'start', 'end', 'lastDate'}.contains);
    final originalStart = c.clear.contains('start') ? null : old?.startsAtUtcMs;
    final originalEnd = c.clear.contains('end') ? null : old?.endsAtUtcMs;
    final startMinute =
        aiMinute(c['start']) ??
        (changesTime && c['allDay'] != 'true' && originalStart != null
            ? aiMinute(aiClock(localInstant(originalStart)))
            : null);
    final endMinute =
        aiMinute(c['end']) ??
        (changesTime && c['allDay'] != 'true' && originalEnd != null
            ? aiMinute(aiClock(localInstant(originalEnd)))
            : null);
    var lastDate = c.date('lastDate', context);
    if (date != null &&
        lastDate == null &&
        changesTime &&
        old?.civilDate != null) {
      final previousLast =
          (c.clear.contains('lastDate') ? null : old?.endCivilDate) ??
          (originalEnd == null
              ? null
              : civilKey(civilDay(localInstant(originalEnd))));
      if (previousLast != null) {
        final offset = parseCivilDay(
          previousLast,
        ).difference(parseCivilDay(old!.civilDate!)).inDays;
        lastDate = civilKey(shiftDay(parseCivilDay(date), offset));
      }
    }
    if (date == null &&
            (startMinute != null || endMinute != null || lastDate != null) ||
        date != null &&
            lastDate != null &&
            (lastDate.compareTo(date) < 0 ||
                parseCivilDay(lastDate).difference(parseCivilDay(date)).inDays >
                    366)) {
      throw const AiFailure('请确认有效的起止日期。');
    }
    final start = !changesTime && originalStart != null
        ? originalStart
        : startMinute == null
        ? null
        : aiWall(date!, startMinute).millisecondsSinceEpoch;
    final moveWithDuration =
        c.action == AiAction.update &&
        c['start'] != null &&
        c['end'] == null &&
        c['lastDate'] == null &&
        !c.clear.contains('lastDate') &&
        start != null &&
        originalStart != null &&
        originalEnd != null;
    final end = moveWithDuration
        ? start + (originalEnd - originalStart)
        : !changesTime && originalEnd != null
        ? originalEnd
        : endMinute == null
        ? null
        : aiWall(lastDate ?? date!, endMinute).millisecondsSinceEpoch;
    if (start != null && end != null && end <= start) {
      throw const AiFailure('结束时间须晚于开始时间。跨天请填写结束日期。');
    }
    if (start == null && end != null && kind == ItemKind.schedule) {
      throw const AiFailure('请补充日程的开始时刻。');
    }
    if (c['allDay'] != null && !{'true', 'false'}.contains(c['allDay'])) {
      throw const AiFailure('全天字段只接受 true 或 false。');
    }
    final allDay =
        c['allDay'] == 'true' ||
        c['allDay'] == null &&
            start == null &&
            end == null &&
            old?.allDay == true;
    if (allDay && (start != null || end != null)) {
      throw const AiFailure('全天日程不能同时填写时刻，请清空时刻或关闭全天。');
    }
    if (lastDate != null && end == null && !allDay) {
      throw const AiFailure('结束日期需要结束时刻或全天标记。');
    }
    final repeat = c.clear.contains('repeat')
        ? null
        : c['repeat'] == null
        ? old?.repeat
        : _enum(RepeatFrequency.values, c['repeat'], '重复规则');
    if (repeat == null && c['until'] != null) {
      throw const AiFailure('填写重复截止日期时，请同时选择每日或每周重复。');
    }
    final finishDate = end != null ? civilDay(localInstant(end)) : null;
    if (selection.course != null &&
        !courses(
          selection.term,
        ).any((record) => record.id == selection.course)) {
      throw const AiFailure('所选课程已失效，请重新选择。');
    }
    final course = selection.course ?? old?.courseId;
    final now = (at ?? context.now).millisecondsSinceEpoch;
    final item = LocalItem(
      id:
          old?.id ??
          freshId ??
          _stable([
            kind.name,
            _normalize(title),
            date,
            start,
            end,
            allDay ? lastDate : null,
            repeat?.name,
            c.date('until', context),
          ]),
      kind: kind,
      title: title,
      source: old?.source ?? ItemSource.manual,
      precision: start != null || end != null
          ? TimePrecision.minute
          : date != null
          ? TimePrecision.date
          : TimePrecision.unknown,
      completeness:
          date == null ||
              (kind != ItemKind.todo && (start == null || end == null))
          ? DataCompleteness.partial
          : DataCompleteness.complete,
      updatedAtUtcMs: now > (old?.updatedAtUtcMs ?? 0)
          ? now
          : old!.updatedAtUtcMs + 1,
      createdAtUtcMs: old?.createdAtUtcMs,
      sourceRecordId: old?.sourceRecordId,
      revision: old?.revision ?? 1,
      civilDate: date,
      startsAtUtcMs: start,
      endsAtUtcMs: end,
      endCivilDate: allDay && !c.clear.contains('lastDate')
          ? lastDate ?? old?.endCivilDate
          : null,
      allDay: allDay,
      location: c.clear.contains('location')
          ? null
          : c['location'] ?? old?.location,
      notes: c.clear.contains('notes') ? null : c['notes'] ?? old?.notes,
      courseId: course,
      color: old?.color,
      reminderMinutes: old == null
          ? LocalItem.newReminder(start)
          : old.reminderMinutes,
      subtasks: old?.subtasks ?? const [],
      completions: old?.completions ?? const {},
      repeat: repeat,
      repeatAnchorDate: repeat != null ? date ?? old?.repeatAnchorDate : null,
      repeatUntil: repeat == null || c.clear.contains('until')
          ? null
          : c.date('until', context) ?? old?.repeatUntil,
      repeatStartMinute: repeat != null && start != null
          ? aiMinute(aiClock(localInstant(start)))
          : null,
      repeatEndMinute: repeat != null && end != null
          ? aiMinute(aiClock(localInstant(end)))
          : null,
      repeatEndDayOffset: repeat != null && finishDate != null && date != null
          ? finishDate.difference(parseCivilDay(date)).inDays
          : null,
    );
    try {
      item.validate();
    } on ArgumentError {
      throw const AiFailure('事项时间、全天状态或重复规则不完整，请编辑后重试。');
    }
    return item;
  }

  _AcademicDraft _academic(AiSelection entry) {
    final c = entry.candidate;
    final selectedTerm = snapshot.read<AcademicTerm>(entry.term);
    final target =
        entry.target == null || !targets(entry).any((m) => m.id == entry.target)
        ? null
        : snapshot.records[entry.target];
    if (c.kind != AiKind.term &&
        (selectedTerm == null || isDemoRecord(entry.term))) {
      throw const AiFailure('请明确选择适用学期。');
    }
    if (c.kind != AiKind.adjustment &&
        c.action != AiAction.add &&
        target == null) {
      throw const AiFailure('请确认要变更的原记录。');
    }
    if (c.kind == AiKind.term && c.action == AiAction.cancel ||
        c.kind == AiKind.course && c.action == AiAction.cancel) {
      throw const AiFailure('学期或整门课程涉及级联内容，请在学业管理中确认删除。');
    }
    if (c.action == AiAction.cancel && c.kind != AiKind.adjustment) {
      return _AcademicDraft(null, target: target);
    }
    DateTime? date(String key) => switch (c.date(key, context)) {
      final value? => parseCivilDay(value),
      null => null,
    };
    DateTime requireDate(String key) =>
        date(key) ?? (throw AiFailure('请填写${aiFields[key]}。'));
    DayRange range({bool single = false}) {
      final first = requireDate('date');
      final last =
          date('lastDate') ?? (single ? first : requireDate('lastDate'));
      if (last.isBefore(first) || last.difference(first).inDays > 400) {
        throw const AiFailure('日期范围无效或超过 400 天。');
      }
      return DayRange(first, last);
    }

    switch (c.kind) {
      case AiKind.term:
        final year = _integer(c['year'], 1900, 2200, '学年');
        final dates = range();
        final first = requireDate('firstWeek');
        final count = _integer(c['weekCount'], 1, 60, '周数');
        if (!dates.contains(first) ||
            !dates.contains(shiftDay(first, (count - 1) * 7))) {
          throw const AiFailure('教学周须落在学期日期内。');
        }
        return _AcademicDraft(
          AcademicTerm(
            season: _enum(TermSeason.values, c['season'], '学期季节'),
            dates: dates,
            firstWeek: first,
            weekCount: count,
          ),
          year: year,
          target: target,
        );
      case AiKind.mark:
        return _AcademicDraft(
          CalendarMark(
            _enum(CalendarMarkKind.values, c['category'], '标记类型'),
            _required(c['title'], '名称'),
            range(single: true),
          ),
          target: target,
        );
      case AiKind.rule:
        final original = requireDate('date');
        final type = _enum(SchoolRuleKind.values, c['category'], '校历规则类型');
        final next = date('lastDate');
        if (!selectedTerm!.data.dates.contains(original) ||
            type == SchoolRuleKind.cancel && next != null ||
            type != SchoolRuleKind.cancel &&
                (next == null || next == original)) {
          throw const AiFailure('请确认学期内原日期和有效的目标日期。');
        }
        return _AcademicDraft(
          SchoolRule(type, original, target: next, note: c['notes']),
          target: target,
        );
      case AiKind.bells:
        final periods = <int, LessonTime>{};
        for (final part in _required(c['periods'], '作息表').split(',')) {
          final match = RegExp(
            r'^([0-9]{1,2})=([0-9:：]{4,5})-([0-9:：]{4,5})$',
          ).firstMatch(part.trim());
          if (match == null) throw const AiFailure('作息示例：1=08:00-08:45。');
          final number = _integer(match[1], 1, 99, '节次');
          final time = LessonTime.clock(
            aiMinute(match[2])!,
            aiMinute(match[3], allowDayEnd: true)!,
          );
          if (periods.containsKey(number) || !time.isValid) {
            throw const AiFailure('作息节次重复或时段无效。');
          }
          periods[number] = time;
        }
        final sorted = periods.keys.toList()..sort();
        for (var i = 1; i < sorted.length; i++) {
          if (periods[sorted[i - 1]]!.last! > periods[sorted[i]]!.first!) {
            throw const AiFailure('作息时间有重叠或顺序错误。');
          }
        }
        return _AcademicDraft(
          CampusBells(
            campus: _required(c['campus'], '校区'),
            dates: range(),
            periods: periods,
          ),
          target: target,
        );
      case AiKind.course:
        final parent = snapshot.read<CourseDetails>(entry.course ?? target?.id);
        if ((entry.course != null || target != null) &&
            parent?.termId != entry.term) {
          throw const AiFailure('请选择本学期的有效课程。');
        }
        final credits = double.tryParse(c['credits'] ?? '');
        if (c['credits'] != null &&
            (credits == null ||
                !credits.isFinite ||
                credits < 0 ||
                credits > 100)) {
          throw const AiFailure('学分格式有误。');
        }
        final old = parent?.data;
        final details = CourseDetails(
          name: _required(c['title'] ?? old?.name, '课程名称'),
          code: c['code'] ?? old?.code,
          teacher: c['teacher'] ?? old?.teacher,
          credits: credits ?? old?.credits,
          location: c.clear.contains('location')
              ? null
              : c['location'] ?? old?.location,
          notes: c['notes'] ?? old?.notes,
          campus: c['campus'] ?? old?.campus,
          color: old?.color,
          online: old?.online ?? false,
          officialInfo: old?.officialInfo ?? const {},
        );
        final single = date('date');
        final weekday = c['weekday'] == null
            ? null
            : _integer(c['weekday'], 1, 7, '星期');
        final weeks = c['weeks'] == null
            ? null
            : _weeks(c['weeks']!, selectedTerm!.data);
        final time = _lessonTime(c);
        if (single == null && (weekday == null) != (weeks == null) ||
            single != null &&
                (weekday != null ||
                    weeks != null ||
                    !selectedTerm!.data.dates.contains(single)) ||
            single == null && weekday == null && time != null) {
          throw const AiFailure('请确认单次日期，或一组教学周和星期。');
        }
        final pattern = single == null && weekday == null
            ? null
            : CoursePattern(
                singleDate: single,
                weekday: weekday,
                weeks: weeks,
                time: time ?? const LessonTime.unknown(),
                teacher: c['teacher'],
                location: c['location'],
                notes: c['notes'],
                campus: c['campus'],
              );
        return _AcademicDraft(details, target: parent, pattern: pattern);
      case AiKind.adjustment:
        final pattern = snapshot.read<CoursePattern>(target?.id);
        if (pattern == null) throw const AiFailure('请选择要修正的课程及原排课。');
        final original = requireDate('date');
        final dateTarget = date('lastDate');
        final type = c.action == AiAction.cancel
            ? AdjustmentKind.cancel
            : _enum(AdjustmentKind.values, c['category'], '修正类型');
        final time = _lessonTime(c);
        if (type == AdjustmentKind.makeup && dateTarget == null ||
            type == AdjustmentKind.cancel &&
                (dateTarget != null || time != null) ||
            dateTarget != null &&
                !selectedTerm!.data.dates.contains(dateTarget)) {
          throw const AiFailure('请检查补课目标日及取消字段。');
        }
        return _AcademicDraft(
          CourseAdjustment(
            type: type,
            scope: AdjustmentScope(ScopeKind.single, date: original),
            baseRevision: pattern.revision,
            baseCourseId: pattern.parentId!,
            target: dateTarget,
            time: time,
            campus: c['campus'],
            location: c['location'],
          ),
          parent: pattern.id,
        );
      default:
        throw const AiFailure('请先选择一个可保存的候选。');
    }
  }
}

class _AcademicDraft {
  const _AcademicDraft(
    this.data, {
    this.target,
    this.pattern,
    this.year,
    this.parent,
  });
  final AcademicData? data;
  final AcademicRecord? target;
  final CoursePattern? pattern;
  final int? year;
  final String? parent;
}

class AiImportService {
  const AiImportService(this.db);
  final StudyFlowDatabase db;

  Future<AiImportWorkspace> read(DateTime now, {String? term}) async {
    final snapshot = await AcademicRepository(db).read();
    return AiImportWorkspace(
      snapshot,
      await DriftLocalItemRepository(db).listActive(),
      AiContext(
        now,
        term == null
            ? AcademicContext(snapshot, now).actual?.data
            : snapshot.read<AcademicTerm>(term)?.data,
      ),
      await _aliases(),
    );
  }

  Future<Map<String, List<String>>> _aliases() async {
    final exists = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='ai_title_history'",
        )
        .getSingleOrNull();
    if (exists == null) return {};
    final rows = await db
        .customSelect(
          'SELECT h.item_id, h.title FROM ai_title_history h JOIN local_items i ON h.item_id=i.id '
          'WHERE i.deleted_at_utc_ms IS NULL ORDER BY h.touched DESC',
        )
        .get();
    final names = <String, List<String>>{};
    for (final row in rows) {
      names
          .putIfAbsent(row.read<String>('item_id'), () => [])
          .add(row.read<String>('title'));
    }
    return names;
  }

  Future<void> _rememberTitle(LocalItem old, LocalItem updated) async {
    if (old.title == updated.title) return;
    await db.customStatement(
      'CREATE TABLE IF NOT EXISTS ai_title_history (item_id TEXT NOT NULL,'
      ' title TEXT NOT NULL, touched INTEGER NOT NULL, PRIMARY KEY(item_id, title))',
    );
    await db.customStatement(
      'INSERT OR REPLACE INTO ai_title_history(item_id,title,touched) VALUES(?,?,?)',
      [old.id, old.title, updated.updatedAtUtcMs],
    );
    await db.customStatement(
      'DELETE FROM ai_title_history WHERE item_id=? AND title NOT IN '
      '(SELECT title FROM ai_title_history WHERE item_id=? ORDER BY touched DESC LIMIT 3)',
      [old.id, old.id],
    );
  }

  Future<({int written, int duplicates})> apply(
    List<AiSelection> selections,
    AiImportWorkspace reviewed,
    DateTime now,
  ) => db.transaction(() async {
    if (selections.isEmpty || selections.length > 60) {
      throw const AiFailure('请选择 1 至 60 条候选。');
    }
    final repository = DriftLocalItemRepository(db);
    final academic = AcademicRepository(db);
    var applied = 0;
    var skipped = 0;
    final live = await read(reviewed.context.now);
    final oldVersion = _versions(reviewed);
    if (_versions(live) != oldVersion) {
      throw const AiFailure('事项或校历已有变化，请刷新预览后重新确认。');
    }
    final touched = <String>{};
    for (final (index, selection) in selections.indexed) {
      final c = selection.candidate;
      if (live.problem(selection) case final issue?) {
        throw AiFailure('第${index + 1}条 · $issue');
      }
      if (_localKind(c.kind) != null) {
        final previous = live._previous(selection);
        if (previous != null && !touched.add(previous.id)) {
          throw const AiFailure('同一原事项被选中多次，请合并修改。');
        }
        if (c.action == AiAction.cancel) {
          if (!await repository.markDeleted(
            previous!.id,
            now.millisecondsSinceEpoch > previous.updatedAtUtcMs
                ? now.millisecondsSinceEpoch
                : previous.updatedAtUtcMs + 1,
          )) {
            throw const AiFailure('原事项已变化。');
          }
        } else {
          final item = live._item(selection, previous, at: now);
          if (previous == null) {
            final rows = await repository.listActive();
            final priorId = await db
                .customSelect(
                  'SELECT id FROM local_items WHERE id = ?',
                  variables: [Variable(item.id)],
                )
                .getSingleOrNull();
            if (rows.any((row) => _duplicate(row, item))) {
              skipped++;
              continue;
            }
            // A deleted or rescheduled row can still own the deterministic
            // id. Preserve its identity/tombstone and insert a distinct row.
            await repository.add(
              priorId == null
                  ? item
                  : live._item(
                      selection,
                      null,
                      at: now,
                      freshId: _stable([
                        item.id,
                        now.microsecondsSinceEpoch,
                        applied,
                      ]),
                    ),
            );
          } else if (_businessEquals(previous, item)) {
            skipped++;
            continue;
          } else {
            if (!await repository.update(item)) {
              throw const AiFailure('原事项已变化。');
            }
            await _rememberTitle(previous, item);
          }
        }
      } else {
        final draft = live._academic(selection);
        final data = draft.data;
        final existing = await academic.read();
        final term = selection.term;
        if (draft.target != null &&
            (c.action != AiAction.add || c.kind != AiKind.course) &&
            !touched.add(draft.target!.id)) {
          throw const AiFailure('同一原记录被选中多次，请合并修改。');
        }
        if (data == null) {
          await academic.remove(draft.target!);
        } else if (data is AcademicTerm) {
          final identical = existing.of<AcademicTerm>().any(
            (row) =>
                _sameData(row.data, data) &&
                existing.read<AcademicYear>(row.parentId)?.data.startYear ==
                    draft.year,
          );
          if (identical && draft.target == null) {
            skipped++;
            continue;
          }
          await academic.saveTerm(
            draft.year!,
            data,
            previous: existing.read<AcademicTerm>(draft.target?.id),
          );
        } else if (data is CourseDetails) {
          var course = existing.read<CourseDetails>(draft.target?.id);
          if (course == null) {
            final same = existing
                .of<CourseDetails>(termId: term)
                .where(
                  (row) =>
                      _normalize(row.data.name) == _normalize(data.name) ||
                      data.code != null && data.code == row.data.code,
                )
                .toList();
            if (same.isNotEmpty) {
              final createdHere =
                  same.length == 1 &&
                  live.snapshot.read<CourseDetails>(same.single.id) == null &&
                  _sameCourse(same.single.data, data);
              if (!createdHere) {
                throw const AiFailure('同学期已有同名或同编号课程，请回到预览指定课程。');
              }
              course = same.single;
            }
          }
          final pattern = draft.pattern;
          if (pattern != null &&
              course != null &&
              existing
                  .of<CoursePattern>(parentId: course.id)
                  .any((row) => _sameData(row.data, pattern)) &&
              c.action == AiAction.add) {
            skipped++;
            continue;
          }
          if (pattern == null && course != null && c.action == AiAction.add) {
            skipped++;
            continue;
          }
          final overlay = course == null
              ? null
              : existing.of<CourseOverlay>(parentId: course.id).firstOrNull;
          await academic.saveCourseWithArrangements(
            termId: term!,
            details: course != null && c.action == AiAction.add
                ? overlay?.data.details ?? course.data
                : data,
            current: course,
            expectedOverlay: overlay,
            removed: const [],
            edits: [if (pattern != null) (pattern: pattern, previous: null)],
          );
        } else {
          if (draft.target == null &&
              existing.records.values.any(
                (row) =>
                    row.deletedAt == null &&
                    row.termId == term &&
                    row.parentId == draft.parent &&
                    _sameData(row.data, data),
              )) {
            skipped++;
            continue;
          }
          await academic.save(
            data,
            termId: term,
            previous: draft.target,
            parentId: draft.parent,
          );
        }
      }
      applied++;
    }
    return (written: applied, duplicates: skipped);
  });
}

String _versions(AiImportWorkspace workspace) => jsonEncode([
  for (final item in workspace.items)
    [item.id, item.revision, item.updatedAtUtcMs],
  (workspace.snapshot.records.values
      .map(
        (row) => '${row.id}/${row.revision}/${row.updatedAt}/${row.deletedAt}',
      )
      .toList()
    ..sort()),
]);

bool _sameData(AcademicData a, AcademicData b) =>
    a.kind == b.kind && jsonEncode(a.toJson()) == jsonEncode(b.toJson());

bool _sameCourse(CourseDetails a, CourseDetails b) =>
    _normalize(a.name) == _normalize(b.name) && a.code == b.code;

String academicSummary(AcademicData data) => data
    .toJson()
    .entries
    .where((entry) => entry.value != null)
    .map((entry) => '${entry.key}：${entry.value}')
    .join(' · ');

String describeItem(LocalItem item) => [
  item.title,
  item.civilDate,
  if (item.startsAtUtcMs case final start?) aiClock(localInstant(start)),
  if (item.endsAtUtcMs case final end?) '结束 ${aiClock(localInstant(end))}',
  item.location,
  item.notes,
].nonNulls.join(' · ');

String _required(String? value, String label) {
  if (value == null || value.trim().isEmpty) throw AiFailure('请填写$label。');
  return value.trim();
}

T _enum<T extends Enum>(List<T> values, String? key, String label) =>
    values.where((value) => value.name == key).firstOrNull ??
    (throw AiFailure('请选择有效的$label。'));

int _integer(String? value, int minimum, int maximum, String label) {
  final number = int.tryParse(value ?? '');
  if (number == null || number < minimum || number > maximum) {
    throw AiFailure('$label须在 $minimum–$maximum 之间。');
  }
  return number;
}

TeachingWeeks _weeks(String value, AcademicTerm term) {
  final match = RegExp(
    r'^([0-9]{1,2})(?:-([0-9]{1,2}))?(?:/(odd|even))?$',
  ).firstMatch(value);
  if (match == null) throw const AiFailure('周次示例：1-16 或 1-15/odd。');
  final first = _integer(match[1], 1, term.weekCount, '首周');
  return TeachingWeeks(
    first,
    _integer(match[2] ?? match[1], first, term.weekCount, '末周'),
    parity: _enum(WeekParity.values, match[3] ?? 'all', '单双周'),
  );
}

LessonTime? _lessonTime(AiCandidate c) {
  var start = aiMinute(c['start']);
  var end = aiMinute(c['end'], allowDayEnd: true);
  if (c['periods'] case final label?) {
    final match = RegExp(r'^([0-9]{1,2})(?:-([0-9]{1,2}))?$').firstMatch(label);
    if (match == null || start != null || end != null) {
      throw const AiFailure('排课应填写节次范围或一对起止时刻。');
    }
    start = _integer(match[1], 1, 99, '起始节次');
    end = _integer(match[2] ?? match[1], start, 99, '结束节次');
    return LessonTime.periods(start, end);
  }
  if (start == null && end == null) return null;
  if (start == null || end == null || end <= start) {
    throw const AiFailure('请确认完整且按先后排序的起止时刻。');
  }
  return LessonTime.clock(start, end);
}

ItemKind? _localKind(AiKind kind) => switch (kind) {
  AiKind.schedule => ItemKind.schedule,
  AiKind.todo => ItemKind.todo,
  AiKind.exam => ItemKind.exam,
  _ => null,
};

String _normalize(String input) =>
    input.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
String _stable(Object? value) =>
    'ai-${sha256.convert(utf8.encode(jsonEncode(value)))}';

bool _duplicate(LocalItem a, LocalItem b) =>
    a.kind == b.kind &&
    _normalize(a.title) == _normalize(b.title) &&
    a.civilDate == b.civilDate &&
    a.startsAtUtcMs == b.startsAtUtcMs &&
    a.endsAtUtcMs == b.endsAtUtcMs &&
    a.endCivilDate == b.endCivilDate &&
    a.repeat == b.repeat &&
    a.repeatUntil == b.repeatUntil;

String _shortTitle(String value) => String.fromCharCodes(value.runes.take(120));
bool _cet(String value) =>
    RegExp(r'四六级|四级|六级|cet[\s-]?[46]', caseSensitive: false).hasMatch(value);
Set<String> _mentionedDates(String value) =>
    RegExp(r'\d{4}-\d{2}-\d{2}').allMatches(value).map((m) => m[0]!).toSet();
AiAction? _changeIntent(String value) {
  if (RegExp(r'取消原|取消这|取消那|取消已有|删除原').hasMatch(value)) return AiAction.cancel;
  if (RegExp(r'改为|改成|改到|改期|更改|修改|移到|清空').hasMatch(value)) {
    return AiAction.update;
  }
  if (RegExp(r'补充|只参加|仅参加|补上').hasMatch(value)) return AiAction.supplement;
  return null;
}

bool _businessEquals(LocalItem a, LocalItem b) =>
    _duplicate(a, b) &&
    a.title == b.title &&
    a.allDay == b.allDay &&
    a.location == b.location &&
    a.notes == b.notes &&
    a.courseId == b.courseId;

bool _relatedCet(String a, String b) {
  if (!_cet(a) || !_cet(b)) return false;
  if (a.contains('四六级') || b.contains('四六级')) return true;
  final four = RegExp(r'四级|cet[\s-]?4', caseSensitive: false);
  return four.hasMatch(a) == four.hasMatch(b);
}
