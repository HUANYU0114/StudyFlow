import 'dart:math';

import 'package:flutter/material.dart';
import '../design/clock_picker.dart';
import '../design/date_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/input_history_repository.dart';
import '../../domain/academic.dart';
import '../../domain/academic_projection.dart';
import '../../domain/input_history.dart';
import '../../domain/item_colors.dart';
import '../../domain/jwxt/src/core/text.dart';
import '../design/input_fields.dart';
import '../design/editor_layout.dart';
import '../../domain/item_timing.dart';
import '../../domain/demo_identity.dart';
import '../../domain/local_item.dart';
import '../design/theme.dart';

extension ItemKindLabels on ItemKind {
  String get label => switch (this) {
    ItemKind.schedule => '日程',
    ItemKind.todo => '待办',
    ItemKind.exam => '考试',
  };
}

String repeatLabel(RepeatFrequency value) =>
    value == RepeatFrequency.daily ? '每天' : '每周';

Future<void> openItemEditor(
  BuildContext context,
  ItemKind kind, {
  LocalItem? item,
  DateTime? initialDay,
  DateTime Function() clock = DateTime.now,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => _ItemEditor(
      kind: kind,
      item: item,
      initialDay: initialDay,
      clock: clock,
    ),
  ),
);

class _ItemEditor extends ConsumerStatefulWidget {
  const _ItemEditor({
    required this.kind,
    required this.clock,
    this.item,
    this.initialDay,
  });

  final ItemKind kind;
  final LocalItem? item;
  final DateTime? initialDay;
  final DateTime Function() clock;

  @override
  ConsumerState<_ItemEditor> createState() => _ItemEditorState();
}

class _ItemEditorState extends ConsumerState<_ItemEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _title;
  late final TextEditingController _location;
  String? _campus;
  String? _courseId;
  late final TextEditingController _notes;
  final _subtasks = <({TextEditingController text, bool done})>[];
  DateTime? _date;
  DateTime? _endDate;
  TimeOfDay? _start;
  TimeOfDay? _end;
  bool _allDay = false;
  int? _color;
  int? _reminder;
  RepeatFrequency? _repeat;
  DateTime? _repeatUntil;
  bool _busy = false;
  String? _error;

  bool get _todo => widget.kind == ItemKind.todo;
  bool get _exam => widget.kind == ItemKind.exam;
  bool get _schedule => widget.kind == ItemKind.schedule;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _title = TextEditingController(text: item?.title);
    _location = TextEditingController(text: item?.location);
    _courseId = item?.courseId;
    _notes = TextEditingController(text: item?.notes);
    if (item == null) {
      _reminder = LocalItem.defaultReminderMinutes;
      if (widget.initialDay case final day?) {
        _date = civilDay(day);
      } else if (!_todo) {
        _date = civilDay(widget.clock());
      }
      return;
    }
    final occurrence = baseOccurrence(item);
    _date = occurrence.day;
    _allDay = item.allDay;
    _start = occurrence.start == null
        ? null
        : TimeOfDay.fromDateTime(occurrence.start!);
    _end = occurrence.end == null
        ? null
        : TimeOfDay.fromDateTime(occurrence.end!);
    final endDay = occurrence.end == null ? null : civilDay(occurrence.end!);
    _endDate = occurrence.lastDay ?? (endDay == _date ? null : endDay);
    _color = item.color;
    _reminder = item.reminderMinutes;
    _repeat = item.repeat;
    _repeatUntil = item.repeatUntil == null
        ? null
        : parseCivilDay(item.repeatUntil!);
    for (final task in item.subtasks) {
      _subtasks.add((
        text: TextEditingController(text: task.title),
        done: task.done,
      ));
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _notes.dispose();
    for (final task in _subtasks) {
      task.text.dispose();
    }
    super.dispose();
  }

  DateTime _timeOn(DateTime day, TimeOfDay time) =>
      DateTime(day.year, day.month, day.day, time.hour, time.minute);

  int _minuteOf(TimeOfDay time) => time.hour * 60 + time.minute;

  String? _optionalText(TextEditingController controller) {
    final text = controller.text.trim();
    return text.isEmpty ? null : text;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final existing = widget.item;
    final now = DateTime.now();
    final date = _date;
    final finishDate = _endDate ?? date;
    final start = date == null || _allDay || _start == null
        ? null
        : _timeOn(date, _start!);
    final end = finishDate == null || _allDay || _end == null || _todo
        ? null
        : _timeOn(finishDate, _end!);
    final repeatAnchor = date == null && _repeat != null
        ? existing?.repeatAnchorDate ?? civilKey(civilDay(now))
        : null;
    if (!_todo && date == null) {
      setState(() => _error = '请选择日期。');
      return;
    }
    if (_schedule && end != null && start == null) {
      setState(() => _error = '填写结束时间时，请先填写开始时间。');
      return;
    }
    if ((start != null && end != null && !end.isAfter(start)) ||
        (date != null &&
            finishDate != null &&
            finishDate.isBefore(date) &&
            (_allDay || end != null))) {
      setState(() => _error = '结束时间必须晚于开始时间，结束日期不能早于开始日期。');
      return;
    }
    final until = _repeat == null ? null : _repeatUntil;
    final anchor =
        date ?? (repeatAnchor == null ? null : parseCivilDay(repeatAnchor));
    if (until != null && anchor != null && until.isBefore(anchor)) {
      setState(() => _error = '重复截止日期不能早于首次日期。');
      return;
    }
    if ((start != null &&
            (_start!.hour != start.hour || _start!.minute != start.minute)) ||
        (end != null &&
            (_end!.hour != end.hour || _end!.minute != end.minute))) {
      setState(() => _error = '该日期在本机时区没有所选时刻，请重新选择。');
      return;
    }
    final timestamp = now.millisecondsSinceEpoch;
    final precision = start != null || end != null
        ? TimePrecision.minute
        : (date == null ? TimePrecision.unknown : TimePrecision.date);
    final item = LocalItem(
      id: existing?.id ?? _newId(),
      kind: widget.kind,
      title: _title.text.trim(),
      source: existing?.source ?? ItemSource.manual,
      sourceRecordId: existing?.sourceRecordId,
      precision: precision,
      civilDate: date == null ? null : civilKey(date),
      startsAtUtcMs: start?.millisecondsSinceEpoch,
      endsAtUtcMs: end?.millisecondsSinceEpoch,
      completeness: existing?.source == ItemSource.official
          ? existing!.completeness
          : (_exam &&
                    (start == null ||
                        end == null ||
                        _optionalText(_location) == null) ||
                _schedule && !_allDay && (start == null || end == null))
          ? DataCompleteness.partial
          : DataCompleteness.complete,
      createdAtUtcMs: existing?.createdAtUtcMs ?? timestamp,
      updatedAtUtcMs: max(timestamp, existing?.updatedAtUtcMs ?? timestamp),
      revision: existing?.revision ?? 1,
      endCivilDate: !_allDay || _endDate == null ? null : civilKey(_endDate!),
      allDay: _allDay,
      location: _optionalText(_location),
      notes: _optionalText(_notes),
      color: _color,
      courseId: _courseId,
      repeat: _repeat,
      repeatAnchorDate: repeatAnchor,
      repeatUntil: until == null ? null : civilKey(until),
      repeatStartMinute: _repeat != null && start != null
          ? _minuteOf(_start!)
          : null,
      repeatEndMinute: _repeat != null && end != null ? _minuteOf(_end!) : null,
      repeatEndDayOffset: _repeat != null && end != null
          ? finishDate!.difference(date!).inDays
          : null,
      reminderMinutes: existing == null
          ? LocalItem.newReminder(
              start?.millisecondsSinceEpoch,
              minutes: _reminder!,
            )
          : _reminder,
      subtasks: [
        for (final task in _subtasks)
          if (task.text.text.trim().isNotEmpty)
            (title: task.text.text.trim(), done: task.done),
      ],
    );
    await _write(() async {
      final repository = ref.read(localItemRepositoryProvider);
      if (existing == null) {
        if (_todo) {
          await repository.add(item, locationCampus: _campus);
        } else {
          final academic = ref.read(academicRepositoryProvider);
          await ref.read(databaseProvider).transaction(() async {
            await repository.add(item, locationCampus: _campus);
            final preferences = (await academic.read()).preferences;
            if (isDemoRecord(preferences.browsingTermId)) {
              await academic.setBrowsing(null);
            }
          });
        }
        return true;
      }
      return repository.update(item, locationCampus: _campus);
    });
  }

  String _newId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> _write(Future<bool> Function() mutate) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await mutate();
      if (!mounted) return;
      if (saved) {
        Navigator.of(context).pop();
        return;
      }
      setState(() => _error = '记录已更新或删除，请关闭后重新打开。');
    } catch (_) {
      if (mounted) setState(() => _error = '写入失败，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final item = widget.item!;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除${item.kind.label}？'),
        content: Text(
          item.repeat == null ? item.title : '「${item.title}」的整个重复系列将被删除。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    await _write(
      () => ref
          .read(localItemRepositoryProvider)
          .markDeleted(
            item.id,
            max(DateTime.now().millisecondsSinceEpoch, item.updatedAtUtcMs),
          ),
    );
  }

  void _setScheduleStart(DateTime? date, TimeOfDay? time) {
    final oldDay = _date;
    final oldStart = _start;
    final oldEnd = _end;
    final oldEndDay = _endDate ?? oldDay;
    _date = date;
    _start = time;
    if (date == null) return;
    if (_allDay && oldDay != null && oldEndDay != null) {
      _endDate = shiftDay(date, oldEndDay.difference(oldDay).inDays);
    } else if (time == null) {
      _end = null;
      _endDate = null;
    } else if (oldDay != null &&
        oldStart != null &&
        oldEndDay != null &&
        oldEnd != null) {
      final duration = _timeOn(
        oldEndDay,
        oldEnd,
      ).difference(_timeOn(oldDay, oldStart));
      if (duration > Duration.zero) {
        final end = _timeOn(date, time).add(duration);
        _end = TimeOfDay.fromDateTime(end);
        _endDate = civilDay(end);
      }
    } else if (_endDate?.isBefore(date) == true) {
      _endDate = null;
    }
  }

  Widget _scheduleRow({required bool start}) {
    final label = start ? '开始' : '结束';
    return Padding(
      padding: const EdgeInsets.only(bottom: FlowMetrics.gap),
      child: Row(
        children: [
          Expanded(
            child: _dateField(
              '$label日期',
              start ? _date : _endDate ?? _date,
              (value) =>
                  start ? _setScheduleStart(value, _start) : _endDate = value,
              clearable: false,
              initial: _date,
            ),
          ),
          if (!_allDay) ...[
            const SizedBox(width: FlowMetrics.gap),
            Expanded(
              child: _timeField(
                '$label时间',
                start ? _start : _end,
                (value) =>
                    start ? _setScheduleStart(_date, value) : _end = value,
                endField: !start,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _dateField(
    String label,
    DateTime? value,
    ValueChanged<DateTime?> set, {
    bool clearable = true,
    DateTime? initial,
  }) {
    return ListTile(
      contentPadding: EdgeInsets.symmetric(horizontal: clearable ? 0 : 10),
      dense: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      tileColor: clearable
          ? null
          : Theme.of(context).colorScheme.primaryContainer,
      title: clearable
          ? Text(label)
          : Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: label),
                  TextSpan(
                    text: '  必填',
                    style: TextStyle(color: context.flow.accent, fontSize: 11),
                  ),
                ],
              ),
            ),
      subtitle: Text(value == null ? '未设置' : civilKey(value)),
      onTap: () async {
        final candidate = value ?? initial ?? civilDay(DateTime.now());
        final picked = await pickCivilDate(context, candidate, label: label);
        if (picked != null && mounted) setState(() => set(civilDay(picked)));
      },
      trailing: value != null && clearable
          ? IconButton(
              tooltip: '清除$label',
              onPressed: () => setState(() => set(null)),
              icon: const Icon(Icons.close),
            )
          : const Icon(Icons.calendar_today_outlined),
    );
  }

  Widget _timeField(
    String label,
    TimeOfDay? value,
    ValueChanged<TimeOfDay?> set, {
    bool endField = false,
  }) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(label),
      subtitle: Text(
        value == null ? '未设置' : clockLabel(value.hour * 60 + value.minute),
      ),
      onTap: () async {
        final now = widget.clock();
        final start = DateTime(
          now.year,
          now.month,
          now.day,
          now.hour,
          now.minute,
        );
        final end = start.add(const Duration(minutes: 1));
        final initialTime = TimeOfDay.fromDateTime(endField ? end : start);
        final picked = await pickClock(
          context,
          _minuteOf(value ?? initialTime),
          label,
        );
        if (picked != null && mounted) {
          setState(() {
            final time = TimeOfDay(hour: picked ~/ 60, minute: picked % 60);
            final initializePair =
                widget.item == null && !_todo && _start == null && _end == null;
            if (!initializePair) {
              set(time);
              return;
            }
            final day = _date ?? civilDay(start);
            final defaultEndDate = _endDate == null || _endDate == day;
            if (endField) {
              _start = TimeOfDay.fromDateTime(start);
              _end = time;
              if (defaultEndDate &&
                  time == initialTime &&
                  civilDay(end) != civilDay(start)) {
                _endDate = shiftDay(day, 1);
              }
            } else {
              final finish = _timeOn(day, time).add(const Duration(minutes: 1));
              _start = time;
              _end = TimeOfDay.fromDateTime(finish);
              if (defaultEndDate) {
                _endDate = civilDay(finish) == day ? null : civilDay(finish);
              }
            }
          });
        }
      },
      trailing: value == null
          ? const Icon(Icons.schedule_outlined)
          : IconButton(
              tooltip: '清除$label',
              onPressed: () => setState(() => set(null)),
              icon: const Icon(Icons.close),
            ),
    );
  }

  Future<void> _pickRelatedCourse(AcademicSnapshot snapshot) async {
    final academic = AcademicContext(snapshot, widget.clock());
    final terms =
        snapshot
            .of<AcademicTerm>()
            .where(
              (term) => !isDemoRecord(term.id) || isDemoRecord(widget.item?.id),
            )
            .toList()
          ..sort((a, b) => b.data.dates.first.compareTo(a.data.dates.first));
    final projection = CourseProjection(snapshot);
    final examTerm = _exam && _date != null
        ? examAcademicTerm(snapshot, _date!)
        : null;
    var termId = _exam
        ? examTerm?.id
        : (academic.actual ?? academic.active)?.id;
    var showTerms = !_exam;
    var search = '';
    final selected = await showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) {
          final courses =
              snapshot
                  .of<CourseDetails>(termId: termId)
                  .where(
                    (course) => termId != null && !projection.isHidden(course),
                  )
                  .toList()
                ..sort((a, b) {
                  if (a.id == b.id) return 0;
                  if (a.id == _courseId) return -1;
                  if (b.id == _courseId) return 1;
                  final order = projection
                      .displayName(a)
                      .compareTo(projection.displayName(b));
                  return order == 0 ? a.id.compareTo(b.id) : order;
                });
          final codesByName = <String, Set<String>>{};
          for (final course in courses) {
            final code = nullIfBlank(course.data.code);
            if (course.source == ItemSource.official && code != null) {
              final name = officialCourseNameKey(course.data.name);
              (codesByName[name] ??= {}).add(course.data.officialCodeKey!);
            }
          }
          final seen = <String>{};
          final options = courses
              .where((course) {
                if (course.source != ItemSource.official) return true;
                final explicit = nullIfBlank(course.data.code);
                final name = officialCourseNameKey(course.data.name);
                final namedCodes = codesByName[name];
                final code = explicit == null
                    ? (namedCodes?.length == 1 ? namedCodes!.single : null)
                    : course.data.officialCodeKey;
                final key = code == null ? 'name:$name' : 'code:$code';
                return seen.add(key);
              })
              .where(
                (course) =>
                    identityNorm(
                      projection.displayName(course),
                    ).contains(search) ||
                    identityNorm(course.data.code ?? '').contains(search),
              )
              .toList();
          return AlertDialog(
            title: const Text('关联课程'),
            content: SizedBox(
              width: 360,
              height: 328,
              child: Column(
                children: [
                  if (_exam && !showTerms)
                    ListTile(
                      dense: true,
                      title: Text(
                        examTerm == null
                            ? '考试学期待确认'
                            : snapshot.termLabel(examTerm),
                      ),
                      trailing: TextButton(
                        onPressed: () => update(() => showTerms = true),
                        child: const Text('其他学期'),
                      ),
                    ),
                  if (showTerms)
                    DropdownButtonFormField<String>(
                      key: ValueKey(termId),
                      initialValue: termId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: '教学学期'),
                      hint: const Text('请选择学期'),
                      items: [
                        for (final term in terms)
                          DropdownMenuItem(
                            value: term.id,
                            child: Text(snapshot.termLabel(term)),
                          ),
                      ],
                      onChanged: (value) => update(() => termId = value),
                    ),
                  TextField(
                    decoration: const InputDecoration(labelText: '搜索课程名称或编号'),
                    onChanged: (value) =>
                        update(() => search = officialCourseNameKey(value)),
                  ),
                  Expanded(
                    child: options.isEmpty
                        ? const Center(child: Text('该学期没有匹配课程'))
                        : ListView(
                            children: [
                              for (final course in options)
                                ListTile(
                                  title: Text(projection.displayName(course)),
                                  subtitle: course.data.code == null
                                      ? null
                                      : Text(course.data.code!),
                                  selected: course.id == _courseId,
                                  onTap: () => Navigator.pop(dialog, course.id),
                                ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              if (_courseId != null)
                TextButton(
                  onPressed: () => Navigator.pop(dialog, ''),
                  child: const Text('取消关联'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('关闭'),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && selected != null) {
      setState(() => _courseId = selected.isEmpty ? null : selected);
    }
  }

  List<Widget> _options(AcademicSnapshot? academic) {
    final courses = _todo || _exam
        ? <AcademicRecord<CourseDetails>>[]
        : academic
                  ?.of<CourseDetails>()
                  .where(
                    (course) =>
                        !isDemoRecord(course.id) ||
                        isDemoRecord(widget.item?.id),
                  )
                  .toList() ??
              [];
    final names = {
      for (final course in courses)
        course.id: CourseProjection(academic!).displayName(course),
      if (_courseId != null && !courses.any((course) => course.id == _courseId))
        _courseId!: '已关联课程',
    };
    final campuses = academic?.campusOptions ?? const <String, String>{};
    return [
      if (!_todo) ...[
        TextField(
          controller: _location,
          decoration: editorDecoration(
            context,
            '地点',
            trailing: IconButton(
              tooltip: '地点候选',
              icon: const Icon(Icons.history_outlined),
              onPressed: () async {
                final repository = InputHistoryRepository(
                  ref.read(databaseProvider),
                );
                final savedCampus = widget.item == null
                    ? null
                    : (await repository.read()).itemCampuses[widget.item!.id];
                if (!mounted) return;
                final inherited = academic
                    ?.read<CourseDetails>(_courseId)
                    ?.data
                    .campus;
                final picked = await pickInputHistory(
                  context,
                  repository,
                  InputKind.location,
                  label: '地点',
                  campuses: campuses,
                  campus: campusKey(_campus ?? savedCampus ?? inherited),
                );
                if (picked != null && mounted) {
                  setState(() {
                    _location.text = picked.text;
                    _campus = picked.campus ?? '';
                  });
                }
              },
            ),
          ),
        ),
        if (_campus case final campus? when campus.isNotEmpty)
          Text(
            '地点校区 · ${campuses[campus] ?? campus.replaceFirst('campus:', '')}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        const SizedBox(height: 8),
      ],
      if ((_todo || _exam) && academic != null) ...[
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('关联课程'),
          subtitle: Text(switch (academic.read<CourseDetails>(_courseId)) {
            final course? => CourseProjection(academic).displayName(course),
            _ => _courseId == null ? (_exam ? '未关联 · 可手动确认' : '未关联') : '已关联课程',
          }),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _pickRelatedCourse(academic),
        ),
        const SizedBox(height: 8),
      ],
      if (_schedule && names.isNotEmpty) ...[
        DropdownButtonFormField<String>(
          initialValue: _courseId,
          isExpanded: true,
          decoration: editorDecoration(context, '关联课程'),
          items: [
            const DropdownMenuItem(child: Text('未关联')),
            for (final entry in names.entries)
              DropdownMenuItem(
                value: entry.key,
                child: Text(
                  entry.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) => setState(() => _courseId = value),
        ),
        const SizedBox(height: 8),
      ],
      TextField(
        controller: _notes,
        decoration: const InputDecoration(labelText: '备注'),
        maxLines: 3,
        minLines: 1,
      ),
      const SizedBox(height: 10),
      if (_schedule)
        DropdownButtonFormField<int>(
          initialValue: _color,
          decoration: const InputDecoration(labelText: '颜色'),
          items: [
            const DropdownMenuItem(child: Text('自动配色')),
            for (final entry in itemColors.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            if (_color != null && !itemColors.containsKey(_color))
              DropdownMenuItem(value: _color, child: const Text('当前颜色')),
          ],
          onChanged: (value) => setState(() => _color = value),
        ),
      if (!_exam) ...[
        const SizedBox(height: 10),
        DropdownButtonFormField<RepeatFrequency>(
          initialValue: _repeat,
          decoration: InputDecoration(
            labelText: '重复周期',
            helperText: _todo && _date == null && _repeat != null
                ? '从保存当天开始，无截止日期'
                : null,
          ),
          items: [
            const DropdownMenuItem(child: Text('不重复')),
            for (final frequency in RepeatFrequency.values)
              DropdownMenuItem(
                value: frequency,
                child: Text(repeatLabel(frequency)),
              ),
          ],
          onChanged: (value) => setState(() => _repeat = value),
        ),
        if (_repeat != null)
          _dateField(
            '重复截止日期',
            _repeatUntil,
            (value) => _repeatUntil = value,
            initial: _date,
          ),
      ],
      const SizedBox(height: 10),
      DropdownButtonFormField<int>(
        initialValue: _reminder,
        decoration: InputDecoration(
          labelText: '提醒',
          helperText: widget.item == null && (_allDay || _start == null)
              ? '设置开始或截止时间后生效'
              : '按本机通知权限和分类开关执行',
        ),
        items: [
          if (widget.item != null)
            const DropdownMenuItem(child: Text('沿用分类设置')),
          const DropdownMenuItem(
            value: LocalItem.reminderOff,
            child: Text('无提醒'),
          ),
          for (final minutes in {
            0,
            5,
            15,
            30,
            60,
            1440,
            if (_reminder != null && _reminder != LocalItem.reminderOff)
              _reminder!,
          }.toList()..sort())
            DropdownMenuItem(
              value: minutes,
              child: Text(minutes == 0 ? '准时' : '提前 $minutes 分钟'),
            ),
        ],
        onChanged: (value) => setState(() => _reminder = value),
      ),
      if (_todo) ...[
        const SizedBox(height: 12),
        for (final (index, task) in _subtasks.indexed)
          Row(
            key: ObjectKey(task.text),
            children: [
              Checkbox(
                semanticLabel: '子任务完成状态',
                value: task.done,
                onChanged: (done) => setState(
                  () => _subtasks[index] = (text: task.text, done: done!),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: task.text,
                  decoration: const InputDecoration(labelText: '子任务'),
                ),
              ),
              IconButton(
                tooltip: '移除子任务',
                onPressed: () {
                  setState(() => _subtasks.removeAt(index));
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => task.text.dispose(),
                  );
                },
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(
              () => _subtasks.add((text: TextEditingController(), done: false)),
            ),
            icon: const Icon(Icons.add),
            label: const Text('添加子任务'),
          ),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.item != null;
    final academic = ref.watch(academicSnapshotProvider).asData?.value;
    final title = '${editing ? '编辑' : '新建'}${widget.kind.label}';
    final fields = IgnorePointer(
      ignoring: _busy,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const EditorSectionTitle('基本信息'),
            if (widget.kind == ItemKind.exam)
              const SizedBox(height: FlowMetrics.editorSectionTop),
            TextFormField(
              key: const ValueKey('item-title'),
              controller: _title,
              decoration: editorDecoration(
                context,
                '${widget.kind.label}名称',
                isRequired: true,
              ),
              validator: (value) =>
                  value == null || value.trim().isEmpty ? '请输入名称' : null,
            ),
            if (_todo) ...[
              _dateField('截止日期', _date, (value) {
                _date = value;
                if (value == null) _start = null;
              }),
              if (_date != null)
                _timeField('截止时间', _start, (value) => _start = value),
            ] else if (_schedule) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('全天'),
                value: _allDay,
                onChanged: (value) => setState(() => _allDay = value),
              ),
              _scheduleRow(start: true),
              _scheduleRow(start: false),
            ] else ...[
              const SizedBox(height: FlowMetrics.editorFieldGap),
              _dateField('考试日期', _date, (value) {
                _date = value;
                if (_endDate?.isBefore(value!) ?? false) _endDate = null;
              }, clearable: false),
              if (!_allDay)
                LayoutBuilder(
                  builder: (context, bounds) {
                    final start = _timeField(
                      '开始时间',
                      _start,
                      (value) => _start = value,
                    );
                    final end = _timeField(
                      '结束时间',
                      _end,
                      (value) => _end = value,
                      endField: true,
                    );
                    return bounds.maxWidth <
                            MediaQuery.textScalerOf(context).scale(255)
                        ? Column(children: [start, end])
                        : Row(
                            children: [
                              Expanded(child: start),
                              const SizedBox(width: FlowMetrics.gap),
                              Expanded(child: end),
                            ],
                          );
                  },
                ),
              if (_allDay || _end != null)
                _dateField(
                  '结束日期',
                  _endDate,
                  (value) => _endDate = value,
                  initial: _date,
                ),
            ],
            if (editing && widget.item!.repeat != null)
              const Text('编辑将应用于整个重复系列。'),
            if (_error case final message?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  message,
                  style: TextStyle(color: context.flow.urgent),
                ),
              ),
            const EditorSectionTitle('补充信息'),
            ..._options(academic),
          ],
        ),
      ),
    );
    return EditorLayout(
      title: title,
      busy: _busy,
      onSave: _save,
      onDelete: editing ? _remove : null,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          FlowMetrics.inset,
          FlowMetrics.field,
          FlowMetrics.inset,
          FlowMetrics.section,
        ),
        child: fields,
      ),
    );
  }
}
