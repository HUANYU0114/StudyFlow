import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../data/academic_repository.dart';
import '../../data/input_history_repository.dart';
import '../../domain/input_history.dart';
import '../../domain/item_colors.dart';
import '../design/input_fields.dart';
import '../design/editor_layout.dart';
import '../design/theme.dart';
import '../design/clock_picker.dart';
import '../design/date_picker.dart';
import '../../domain/academic.dart';
import '../../domain/academic_projection.dart';
import '../../domain/item_timing.dart';
import '../../domain/local_item.dart';

const termSeasons = {
  TermSeason.autumn: '秋季',
  TermSeason.spring: '春季',
  TermSeason.summer: '夏季',
};
const markKinds = {
  CalendarMarkKind.winterBreak: '寒假',
  CalendarMarkKind.summerBreak: '暑假',
  CalendarMarkKind.examWeek: '考试周',
  CalendarMarkKind.important: '学校重要日期',
  CalendarMarkKind.festival: '节日',
  CalendarMarkKind.anniversary: '纪念日',
  CalendarMarkKind.birthday: '生日',
};
const schoolRuleKinds = {
  SchoolRuleKind.cancel: '整日停课',
  SchoolRuleKind.move: '整日调课',
  SchoolRuleKind.makeup: '沿用某日课表补课',
};
const adjustmentKinds = {
  AdjustmentKind.change: '调整时间、地点或项目',
  AdjustmentKind.cancel: '停课',
  AdjustmentKind.makeup: '补课',
  AdjustmentKind.restore: '恢复原安排',
};
const scopeKinds = {
  ScopeKind.single: '仅本次',
  ScopeKind.weeks: '指定教学周',
  ScopeKind.onward: '本次及之后',
  ScopeKind.all: '这组安排的整个学期',
};
const weekdayLabels = {
  1: '周一',
  2: '周二',
  3: '周三',
  4: '周四',
  5: '周五',
  6: '周六',
  7: '周日',
};
const parityLabels = {
  WeekParity.all: '所有选中周',
  WeekParity.odd: '仅单周',
  WeekParity.even: '仅双周',
};
const timeKinds = {
  LessonTimeKind.unknown: '时间未知',
  LessonTimeKind.periods: '按节次',
  LessonTimeKind.clock: '指定时刻',
};
const courseColors = itemColors;

String clockMinute(int minute) =>
    "${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}";

String localClock(DateTime time) => clockMinute(time.hour * 60 + time.minute);
String dateSpan(DayRange dates) => dates.first == dates.last
    ? civilKey(dates.first)
    : '${civilKey(dates.first)} 至 ${civilKey(dates.last)}';

String lessonTimeLabel(LessonTime time) => switch (time.kind) {
  LessonTimeKind.unknown => '时间未知',
  LessonTimeKind.periods =>
    time.first == time.last
        ? '第 ${time.first} 节'
        : '第 ${time.first}–${time.last} 节',
  LessonTimeKind.clock =>
    '${clockMinute(time.first!)}–${clockMinute(time.last!)}',
};

String _weekList(Set<int> weeks) => (weeks.toList()..sort()).join('、');

String patternLabel(CoursePattern pattern) {
  if (pattern.singleDate case final day?) return civilKey(day);
  final rule = pattern.weeks!;
  final range = rule.include.isEmpty
      ? '${rule.first}–${rule.last}'
      : _weekList(rule.include);
  return '${weekdayLabels[pattern.weekday]} · 第 $range 周'
      '${rule.parity == WeekParity.all ? '' : ' · ${parityLabels[rule.parity]}'}';
}

String scopeLabel(AdjustmentScope scope) => switch (scope.kind) {
  ScopeKind.single => civilKey(scope.date!),
  ScopeKind.weeks => '第 ${_weekList(scope.weeks)} 周',
  ScopeKind.onward => '${civilKey(scope.date!)} 起',
  ScopeKind.all => '这组安排的整个学期',
};

Future<DateTime?> pickAcademicDate(
  BuildContext context,
  DateTime initial, {
  required String label,
}) => pickCivilDate(context, initial, label: label);

Future<void> editTerm(
  BuildContext context,
  AcademicRepository repository,
  AcademicSnapshot snapshot,
  DateTime now, {
  AcademicRecord<AcademicTerm>? item,
}) {
  final term = item?.data;
  final year = snapshot.read<AcademicYear>(item?.parentId)?.data;
  return _edit(
    context,
    term == null ? '新增学期' : '编辑学期',
    {
      '学年起始年份': (year?.startYear ?? (now.month >= 8 ? now.year : now.year - 1))
          .toString(),
      '学期':
          term?.season ??
          (now.month >= 8 || now.month == 1
              ? TermSeason.autumn
              : TermSeason.spring),
      '开始日期': term?.dates.first,
      '结束日期': term?.dates.last,
      '首教学周起始日': term?.firstWeek,
      '教学周数': term?.weekCount.toString(),
    },
    (form) => [
      form.textField('学年起始年份', numeric: true),
      form.menu('学期', termSeasons),
      form.dateField('开始日期'),
      form.dateField('结束日期', initial: form.value('开始日期')),
      form.dateField('首教学周起始日', initial: form.value('开始日期')),
      form.textField('教学周数', numeric: true),
    ],
    (form) async {
      await repository.saveTerm(
        form.number('学年起始年份'),
        AcademicTerm(
          season: form.value<TermSeason>('学期')!,
          dates: form.dates,
          firstWeek: form.day('首教学周起始日'),
          weekCount: form.number('教学周数'),
        ),
        previous: item,
        select: item == null,
        today: now,
      );
    },
    page: true,
  );
}

Future<void> editMark(
  BuildContext context,
  AcademicRepository repository,
  AcademicRecord<AcademicTerm>? term, {
  AcademicRecord<CalendarMark>? item,
  DateTime? initial,
}) {
  final mark = item?.data;
  final personal = term == null;
  final first = term?.data.dates.first ?? initial ?? civilDay(DateTime.now());
  return _edit(
    context,
    mark == null ? '新增日期标记' : '编辑日期标记',
    {
      '名称': mark?.name,
      '标记类型':
          mark?.type ??
          (personal
              ? CalendarMarkKind.anniversary
              : CalendarMarkKind.important),
      '每年重复': mark?.repeatsYearly ?? false,
      '开始日期': mark?.dates.first ?? (personal ? first : null),
      '结束日期': mark?.dates.last,
    },
    (form) => [
      form.textField('名称'),
      form.menu('标记类型', {
        for (final entry in markKinds.entries)
          if (personal
              ? const {
                  CalendarMarkKind.anniversary,
                  CalendarMarkKind.birthday,
                  CalendarMarkKind.festival,
                }.contains(entry.key)
              : !const {
                  CalendarMarkKind.anniversary,
                  CalendarMarkKind.birthday,
                }.contains(entry.key))
            entry.key: entry.value,
      }),
      form.dateField('开始日期', initial: first),
      if (personal) form.menu('每年重复', const {false: '仅一次', true: '每年'}),
      if (!personal)
        form.dateField(
          '结束日期',
          clear: true,
          initial: form.value('开始日期') ?? first,
        ),
    ],
    (form) async {
      final day = form.value<DateTime>('开始日期') ?? first;
      await repository.save(
        CalendarMark(
          form.value<CalendarMarkKind>('标记类型')!,
          form.requiredText('名称'),
          personal ? DayRange(day, day) : form.dates,
          repeatsYearly: personal && form.value<bool>('每年重复') == true,
        ),
        termId: term?.id,
        previous: item,
      );
    },
  );
}

Future<void> editSchoolRule(
  BuildContext context,
  AcademicRepository repo,
  AcademicRecord<AcademicTerm> term, {
  AcademicRecord<SchoolRule>? item,
}) {
  final rule = item?.data;
  return _edit(
    context,
    rule == null ? '新增学校规则' : '编辑学校规则',
    {
      '规则': rule?.type ?? SchoolRuleKind.cancel,
      '原课表日期': rule?.date,
      '调整至日期': rule?.target,
      '备注': rule?.note,
    },
    (form) => [
      form.menu('规则', schoolRuleKinds),
      form.dateField('原课表日期', initial: term.data.dates.first),
      if (form.value('规则') != SchoolRuleKind.cancel)
        form.dateField(
          '调整至日期',
          initial: form.value('原课表日期') ?? term.data.dates.first,
        ),
      form.textField('备注'),
    ],
    (form) async {
      final type = form.value<SchoolRuleKind>('规则')!;
      await repo.save(
        SchoolRule(
          type,
          form.day('原课表日期'),
          target: type == SchoolRuleKind.cancel ? null : form.day('调整至日期'),
          note: form.optionalText('备注'),
        ),
        termId: term.id,
        previous: item,
      );
    },
  );
}

Future<void> addCampus(BuildContext context, AcademicRepository repository) =>
    _edit(
      context,
      '新增校区',
      {},
      (form) => [form.textField('校区名称')],
      (form) =>
          repository.saveCalendarDisplay(campusName: form.requiredText('校区名称')),
    );

Future<void> editBells(
  BuildContext context,
  AcademicRepository repo,
  AcademicRecord<AcademicTerm> term, {
  AcademicRecord<CampusBells>? copy,
  String? initialCampus,
  EffectiveLesson? lesson,
  Map<int, LessonTime>? builtIn,
}) async {
  final snapshot = await repo.read();
  if (!context.mounted) return;
  final today = civilDay(DateTime.now());
  final first = today.isBefore(term.data.dates.first)
      ? term.data.dates.first
      : today;
  if (term.data.dates.last.isBefore(first)) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已结束学期的作息保留用于历史回看。')));
    return;
  }
  final profile =
      copy?.data ??
      (lesson == null
          ? null
          : resolveCampusBells(snapshot, term.id, initialCampus, lesson.date));
  final slots = builtIn ?? profile?.periods ?? const <int, LessonTime>{};
  final time = lesson?.time;
  final periods = <int>{
    ...slots.keys,
    if (time != null && time.kind == LessonTimeKind.periods && time.isValid)
      for (var number = time.first!; number <= time.last!; number++) number,
  };
  return _edit(
    context,
    profile == null && builtIn == null ? '新增作息' : '编辑作息',
    {
      '校区': campusKey(profile?.campus) ?? initialCampus,
      '开始日期': profile?.dates.first.isAfter(first) == true
          ? profile!.dates.first
          : first,
      '结束日期': term.data.dates.last,
      '节次': periods.isEmpty ? <int>{1} : periods,
      for (final entry in slots.entries) ...{
        '第 ${entry.key} 节开始': entry.value.first,
        '第 ${entry.key} 节结束': entry.value.last,
      },
    },
    (form) => [
      if (builtIn == null) ...[
        form.campus(snapshot, repo, blank: '使用新作息名称'),
        if (form.value<String>('校区') == null)
          form.textField('新作息名称', isRequired: true),
      ] else
        Text(snapshot.campusLabel(initialCampus) ?? '内置作息'),
      const Text('新版本从所选日期生效。既往作息保留用于回看。'),
      Row(
        children: [
          Expanded(child: form.dateField('开始日期')),
          Expanded(child: form.dateField('结束日期', initial: form.value('开始日期'))),
        ],
      ),
      for (final n in form.value<Set<int>>('节次')!.toList()..sort())
        Row(
          children: [
            SizedBox(width: 28, child: Text('$n')),
            Expanded(child: form.timeField('第 $n 节开始', compact: true)),
            Expanded(child: form.timeField('第 $n 节结束', compact: true)),
            IconButton(
              tooltip: '移除第 $n 节',
              onPressed: () =>
                  form.change(() => form.value<Set<int>>('节次')!.remove(n)),
              icon: const Icon(Icons.remove_circle_outline),
            ),
          ],
        ),
      form.menu('添加节次', {
        for (var n = 1; n <= 30; n++)
          if (!form.value<Set<int>>('节次')!.contains(n)) n: '第 $n 节',
      }),
    ],
    (form) async {
      final campus = form.value<String>('校区');
      final name = campus == null ? form.requiredText('新作息名称') : null;
      final key = campus ?? campusKey(name);
      if (key == null) throw const FormatException('请填写作息名称。');
      if (name != null && snapshot.campusOptions.containsKey(key)) {
        throw const FormatException('作息名称已存在，请选择已有作息。');
      }
      if (form.dates.first.isBefore(first) ||
          form.dates.last.isAfter(term.data.dates.last)) {
        throw const FormatException('生效日期须在今天及本学期结束之间。');
      }
      final slots = {
        for (final number in form.value<Set<int>>('节次')!)
          number: form.clockRange('第 $number 节开始', '第 $number 节结束'),
      };
      await repo.database.transaction(() async {
        await repo.save(
          CampusBells(campus: key, dates: form.dates, periods: slots),
          termId: term.id,
        );
        if (name != null) await repo.saveCalendarDisplay(campusName: name);
      });
    },
  );
}

Future<AcademicRecord<CourseDetails>?> editCourse(
  BuildContext context,
  AcademicRepository repo,
  AcademicSnapshot snapshot,
  AcademicRecord<AcademicTerm> term, {
  AcademicRecord<CourseDetails>? item,
  DateTime? selectedDay,
  bool addArrangement = false,
}) => Navigator.push<AcademicRecord<CourseDetails>>(
  context,
  MaterialPageRoute(
    builder: (_) => _CourseEditor(
      repository: repo,
      snapshot: snapshot,
      term: term,
      item: item,
      selectedDay: selectedDay,
      addArrangement: addArrangement,
    ),
  ),
);

Future<void> addPattern(
  BuildContext context,
  AcademicRepository repository,
  AcademicRecord<AcademicTerm> term,
  AcademicRecord<CourseDetails> course,
) async {
  final snapshot = await repository.read();
  if (context.mounted) {
    await editCourse(
      context,
      repository,
      snapshot,
      term,
      item: course,
      addArrangement: true,
    );
  }
}

class _CourseEditor extends StatefulWidget {
  const _CourseEditor({
    required this.repository,
    required this.snapshot,
    required this.term,
    this.item,
    this.selectedDay,
    required this.addArrangement,
  });

  final AcademicRepository repository;
  final AcademicSnapshot snapshot;
  final AcademicRecord<AcademicTerm> term;
  final AcademicRecord<CourseDetails>? item;
  final DateTime? selectedDay;
  final bool addArrangement;

  @override
  State<_CourseEditor> createState() => _CourseEditorState();
}

class _CourseEditorState extends State<_CourseEditor> {
  late final _Fields course;
  final arrangements = <_ArrangementDraft>[];
  final removed = <AcademicRecord<CoursePattern>>[];
  final corrections = <String, CourseAdjustment>{};
  _ArrangementDraft? invalidArrangement;
  bool busy = false;
  String? error;

  AcademicSnapshot get snapshot => widget.snapshot;
  AcademicRepository get repo => widget.repository;
  AcademicRecord<AcademicTerm> get term => widget.term;
  late AcademicRecord<CourseDetails>? item = widget.item;

  @override
  void initState() {
    super.initState();
    course = _Fields(context, {}, setState);
    _load(item);
    if (item == null || widget.addArrangement) _add();
  }

  void _load(AcademicRecord<CourseDetails>? record) {
    final data = record == null
        ? null
        : CourseProjection(snapshot).details(record);
    course.values.addAll({
      '课程名称': data?.name,
      '课程代码': data?.code,
      '教师': data?.teacher,
      '地点': data?.location,
      '校区': record == null
          ? snapshot.preferences.defaultTimetable(term.id)
          : campusKey(data?.campus),
      '颜色': data?.color,
      '学分': data?.credits?.toString(),
      '备注': data?.notes,
    });
    for (final entry in course.controllers.entries) {
      entry.value.text = course.value<String>(entry.key) ?? '';
    }
    for (final draft in arrangements) {
      draft.dispose();
    }
    arrangements.clear();
    removed.clear();
    corrections.clear();
    if (record != null) {
      for (final pattern in snapshot.of<CoursePattern>(parentId: record.id)) {
        arrangements.add(
          _ArrangementDraft(
            context,
            setState,
            term.data,
            widget.selectedDay,
            previous: pattern,
          ),
        );
      }
    }
  }

  void _add() => arrangements.add(
    _ArrangementDraft(context, setState, term.data, widget.selectedDay),
  );

  @override
  void dispose() {
    for (final controller in course.controllers.values) {
      controller.dispose();
    }
    for (final draft in arrangements) {
      draft.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      invalidArrangement = null;
    });
    _ArrangementDraft? beingValidated;
    final editsForError = <_ArrangementDraft>[];
    try {
      final creditsText = course.optionalText('学分');
      final credits = creditsText == null ? null : double.tryParse(creditsText);
      if (creditsText != null &&
          (credits == null || !credits.isFinite || credits < 0)) {
        throw const FormatException('学分应为数值。');
      }
      final details = CourseDetails(
        name: course.requiredText('课程名称'),
        code: course.optionalText('课程代码'),
        teacher: course.optionalText('教师'),
        location: course.optionalText('地点'),
        campus: course.value('校区'),
        color: course.value('颜色'),
        credits: credits,
        notes: course.optionalText('备注'),
      );
      final edits = <(_ArrangementDraft, CoursePattern)>[];
      for (final draft in arrangements) {
        if (draft.previous?.source == ItemSource.official) continue;
        beingValidated = draft;
        final pattern = draft.read(term.data);
        beingValidated = null;
        edits.add((draft, pattern));
        editsForError.add(draft);
      }
      final saved = await repo.saveCourseWithArrangements(
        termId: term.id,
        details: details,
        current: item,
        removed: removed,
        corrections: corrections,
        expectedOverlay: item == null
            ? null
            : snapshot.of<CourseOverlay>(parentId: item!.id).firstOrNull,
        edits: [
          for (final (draft, pattern) in edits)
            (pattern: pattern, previous: draft.previous),
        ],
      );
      if (mounted) Navigator.pop(context, saved);
    } on FormatException catch (failure) {
      if (failure is CourseArrangementFailure) {
        beingValidated = editsForError[failure.index];
      }
      if (mounted) {
        setState(() {
          invalidArrangement = beingValidated;
          error = failure.message;
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = '保存失败，请重试。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _removeArrangement(_ArrangementDraft draft) async {
    if (draft.previous != null) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('保存时移除此上课安排？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('移除'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() {
      if (draft.previous case final previous?) removed.add(previous);
      arrangements.remove(draft);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => draft.dispose());
  }

  @override
  Widget build(BuildContext context) {
    final color = course.value<int>('颜色');
    return EditorLayout(
      title: item == null ? '添加课程' : '编辑课程',
      busy: busy,
      onSave: _save,
      child: Column(
        children: [
          if (error case final message?
              when invalidArrangement == null &&
                  message != '请填写课程名称。' &&
                  message != '学分应为数值。')
            ListTile(
              dense: true,
              leading: const Icon(Icons.error_outline),
              title: Text(
                message,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Expanded(
            child: IgnorePointer(
              ignoring: busy,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  16,
                  FlowMetrics.field,
                  16,
                  24,
                ),
                children: [
                  course.textField(
                    '课程名称',
                    isRequired: true,
                    error: error == '请填写课程名称。' ? error : null,
                    history: InputHistoryRepository(repo.database),
                    kind: InputKind.course,
                  ),
                  course.campus(snapshot, repo),
                  const SizedBox(height: FlowMetrics.gap),
                  Row(
                    children: [
                      Expanded(
                        child: course.menu('颜色', {
                          ...courseColors,
                          if (color != null && !courseColors.containsKey(color))
                            color: '原颜色',
                        }, blank: '默认'),
                      ),
                      const SizedBox(width: FlowMetrics.field),
                      Expanded(
                        child: course.textField(
                          '学分',
                          numeric: true,
                          compact: true,
                        ),
                      ),
                    ],
                  ),
                  course.textField('备注', compact: true),
                  const EditorSectionTitle('上课安排'),
                  for (final (index, draft) in arrangements.indexed) ...[
                    if (draft.previous?.source == ItemSource.official)
                      ListTile(
                        title: Text(patternLabel(draft.previous!.data)),
                        subtitle: Text(
                          corrections.containsKey(draft.previous!.id)
                              ? '已填写个人修正 · 保存课程后生效'
                              : '官方安排 · 可为指定日期或周次添加修正',
                        ),
                        trailing: const Icon(Icons.edit_outlined),
                        onTap: () => editAdjustment(
                          context,
                          repo,
                          term,
                          draft.previous!,
                          staged: corrections[draft.previous!.id],
                          onStage: (value) => setState(
                            () => corrections[draft.previous!.id] = value,
                          ),
                        ),
                      )
                    else
                      KeyedSubtree(
                        key: ObjectKey(draft),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(child: draft.dateControl(term.data)),
                                IconButton(
                                  tooltip: '安排 ${index + 1} 高级设置',
                                  icon: Icon(
                                    draft.advanced
                                        ? Icons.expand_less
                                        : Icons.more_horiz,
                                  ),
                                  onPressed: () => setState(
                                    () => draft.advanced = !draft.advanced,
                                  ),
                                ),
                                IconButton(
                                  tooltip: '移除安排 ${index + 1}',
                                  icon: const Icon(Icons.close),
                                  onPressed: () => _removeArrangement(draft),
                                ),
                              ],
                            ),
                            if (identical(invalidArrangement, draft) &&
                                error != null)
                              Text(
                                error!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ...draft.widgets(
                              snapshot,
                              repo,
                              term,
                              course.value('校区'),
                            ),
                            const Divider(),
                          ],
                        ),
                      ),
                  ],
                  OutlinedButton.icon(
                    onPressed: () => setState(_add),
                    icon: const Icon(Icons.add),
                    label: const Text('新增上课安排'),
                  ),
                  ExpansionTile(
                    title: const Text('课程高级设置'),
                    tilePadding: EdgeInsets.zero,
                    children: [
                      if (item != null &&
                          CourseProjection(snapshot).details(item!).teacher !=
                              null)
                        course.textField(
                          '教师',
                          history: InputHistoryRepository(repo.database),
                          kind: InputKind.teacher,
                          compact: true,
                        ),
                      if (item != null &&
                          CourseProjection(snapshot).details(item!).location !=
                              null)
                        course.textField(
                          '地点',
                          history: InputHistoryRepository(repo.database),
                          kind: InputKind.location,
                          campuses: snapshot.campusOptions,
                          compact: true,
                        ),
                      course.textField('课程代码', compact: true),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ArrangementDraft {
  _ArrangementDraft(
    BuildContext context,
    void Function(VoidCallback) change,
    AcademicTerm term,
    DateTime? day, {
    this.previous,
  }) {
    final pattern = previous?.data;
    final time = pattern?.time;
    fields = _Fields(context, {
      '安排类型': pattern?.singleDate != null,
      '上课日期': pattern?.singleDate,
      '星期': pattern?.weekday ?? day?.weekday ?? term.firstWeek.weekday,
      '教学周': {
        for (var week = 1; week <= term.weekCount; week++)
          if (pattern?.weeks?.contains(week) ?? true) week,
      },
      '起始节次': time?.kind == LessonTimeKind.periods ? time!.first : 1,
      '结束节次': time?.kind == LessonTimeKind.periods ? time!.last : 1,
      '开始时刻': time?.kind == LessonTimeKind.clock ? time!.first : null,
      '结束时刻': time?.kind == LessonTimeKind.clock ? time!.last : null,
      '自定义时间': time?.kind == LessonTimeKind.clock,
      '时间待定': time?.kind == LessonTimeKind.unknown,
      '校区': campusKey(pattern?.campus),
      '授课教师': pattern?.teacher,
      '上课地点': pattern?.location,
      '安排备注': pattern?.notes,
    }, change);
  }

  final AcademicRecord<CoursePattern>? previous;
  late final _Fields fields;
  bool advanced = false;

  void dispose() {
    for (final controller in fields.controllers.values) {
      controller.dispose();
    }
  }

  CoursePattern read(AcademicTerm term) {
    final f = fields;
    final single = f.value<bool>('安排类型')!;
    final selected = single ? null : f.selectedWeeks('教学周');
    final original = previous?.data.weeks;
    final unchanged =
        selected != null &&
        original != null &&
        List.generate(
          term.weekCount,
          (i) => i + 1,
        ).every((n) => selected.contains(n) == original.contains(n));
    final weeks = selected == null
        ? null
        : unchanged
        ? original
        : TeachingWeeks(
            selected.reduce((a, b) => a < b ? a : b),
            selected.reduce((a, b) => a > b ? a : b),
            include: _isContinuous(selected) ? const {} : selected,
          );
    return CoursePattern(
      singleDate: single ? f.day('上课日期') : null,
      weekday: single ? null : f.value('星期'),
      weeks: weeks,
      time: f.value<bool>('时间待定')!
          ? const LessonTime.unknown()
          : f.value<bool>('自定义时间')!
          ? f.clockRange('开始时刻', '结束时刻')
          : LessonTime.periods(f.value('起始节次')!, f.value('结束节次')!),
      campus: f.value('校区'),
      teacher: f.optionalText('授课教师'),
      location: f.optionalText('上课地点'),
      notes: f.optionalText('安排备注'),
    );
  }

  Widget dateControl(AcademicTerm term) {
    final f = fields;
    final single = f.value<bool>('安排类型')!;
    final day = f.value<DateTime>('上课日期');
    final selected = f.value<Set<int>>('教学周')!;
    Future<void> pick(bool once) async {
      if (once) {
        final picked = await pickAcademicDate(
          f.context,
          day ?? term.firstWeek,
          label: '上课日期',
        );
        if (picked != null && f.context.mounted) {
          f.change(() => f.values.addAll({'安排类型': true, '上课日期': picked}));
        }
      } else {
        final picked = await _pickTeachingWeeks(
          f.context,
          term.weekCount,
          selected,
        );
        if (picked != null && f.context.mounted) {
          f.change(() => f.values.addAll({'安排类型': false, '教学周': picked}));
        }
      }
    }

    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.date_range_outlined, size: 19),
      title: Text(single ? '上课日期' : '教学周'),
      subtitle: Text(
        single
            ? (day == null ? '未设置' : civilKey(day))
            : _weeksSummary(selected),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => pick(single),
      trailing: PopupMenuButton<bool>(
        tooltip: '切换教学周或单次日期',
        icon: const Icon(Icons.swap_horiz, size: 18),
        initialValue: single,
        onSelected: pick,
        itemBuilder: (_) => const [
          PopupMenuItem(value: false, child: Text('按教学周重复')),
          PopupMenuItem(value: true, child: Text('单次安排')),
        ],
      ),
    );
  }

  List<Widget> widgets(
    AcademicSnapshot snapshot,
    AcademicRepository repo,
    AcademicRecord<AcademicTerm> term,
    String? defaultCampus,
  ) {
    final f = fields;
    final single = f.value<bool>('安排类型')!;
    final custom = f.value<bool>('自定义时间')!;
    final unknown = f.value<bool>('时间待定')!;
    final weekday = f.value<int>('星期')!;
    final first = f.value<int>('起始节次')!;
    final last = f.value<int>('结束节次')!;
    final selected = f.value<Set<int>>('教学周')!;
    final overrideCampus = f.value<String>('校区');
    final campus = campusKey(overrideCampus ?? defaultCampus);
    final date = single
        ? f.value<DateTime>('上课日期')
        : selected.isEmpty
        ? null
        : term.data.dateOf(selected.reduce((a, b) => a < b ? a : b), weekday);
    final applicable = date == null
        ? null
        : resolveCampusBells(snapshot, term.id, campus, date);
    final periods = applicable?.periods ?? const <int, LessonTime>{};
    final maxPeriod = periods.keys.fold(0, math.max);
    final timeStart = periods[first]?.first;
    final timeEnd = periods[last]?.last;
    final resolved =
        timeStart != null &&
        timeEnd != null &&
        List.generate(
          last - first + 1,
          (i) => first + i,
        ).every(periods.containsKey);
    final hasNotes = f.optionalText('安排备注') != null;
    final history = InputHistoryRepository(repo.database);

    Future<void> chooseSchedule() async {
      final result = await _pickPeriods(
        f.context,
        weekday,
        first,
        last,
        math.max(last, maxPeriod == 0 ? 30 : maxPeriod),
        reference: periods,
        showWeekday: !single,
        showPeriods: !custom && !unknown,
      );
      if (result != null && f.context.mounted) {
        f.change(
          () => f.values.addAll({
            '星期': result.$1,
            '起始节次': result.$2,
            '结束节次': result.$3,
          }),
        );
      }
    }

    return [
      ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.schedule_outlined, size: 19),
        title: Text(
          custom || unknown
              ? '上课时间'
              : single
              ? '节次'
              : '星期与节次',
        ),
        subtitle: Text(
          [
            if (!single) weekdayLabels[weekday]!,
            if (custom)
              '自定义时间'
            else if (unknown)
              '时间待定'
            else ...[
              lessonTimeLabel(LessonTime.periods(first, last)),
              if (resolved) '${clockLabel(timeStart)}–${clockLabel(timeEnd)}',
            ],
          ].join(' · '),
        ),
        onTap: single && (custom || unknown) ? null : chooseSchedule,
        trailing: PopupMenuButton<LessonTimeKind>(
          tooltip: '选择时间方式',
          icon: const Icon(Icons.more_vert, size: 19),
          initialValue: custom
              ? LessonTimeKind.clock
              : unknown
              ? LessonTimeKind.unknown
              : LessonTimeKind.periods,
          onSelected: (mode) => f.change(() {
            f.values['自定义时间'] = mode == LessonTimeKind.clock;
            f.values['时间待定'] = mode == LessonTimeKind.unknown;
          }),
          itemBuilder: (_) => [
            const PopupMenuItem(
              value: LessonTimeKind.periods,
              child: Text('按节次'),
            ),
            const PopupMenuItem(
              value: LessonTimeKind.clock,
              child: Text('自定义时间'),
            ),
            if (unknown)
              const PopupMenuItem(
                value: LessonTimeKind.unknown,
                child: Text('时间待定'),
              ),
          ],
        ),
      ),
      if (custom)
        Row(
          children: [
            Expanded(child: f.timeField('开始时刻', compact: true)),
            Expanded(child: f.timeField('结束时刻', compact: true)),
          ],
        ),
      if (!custom && !unknown && !resolved)
        TextButton(
          onPressed: () =>
              editBells(f.context, repo, term, initialCampus: campus),
          child: const Text('缺少适用作息 · 配置后显示在时间轴'),
        ),
      f.textField(
        '授课教师',
        hint: '留空沿用课程信息',
        history: history,
        kind: InputKind.teacher,
        compact: true,
      ),
      f.textField(
        '上课地点',
        hint: '留空沿用课程信息',
        history: history,
        kind: InputKind.location,
        campuses: snapshot.campusOptions,
        preferredCampus: campus,
        compact: true,
        applyLocationCampus: false,
      ),
      if (overrideCampus != null || hasNotes)
        Padding(
          padding: const EdgeInsets.only(bottom: FlowMetrics.compact),
          child: Text(
            [
              if (overrideCampus != null)
                '特殊校区 ${snapshot.campusLabel(overrideCampus)}',
              if (hasNotes) '有安排备注',
            ].join(' · '),
            style: Theme.of(f.context).textTheme.bodySmall,
          ),
        ),
      if (advanced) ...[
        f.campus(snapshot, repo, blank: '沿用课程校区'),
        const SizedBox(height: FlowMetrics.compact),
        f.textField('安排备注', lines: 2, compact: true),
      ],
    ];
  }
}

bool _isContinuous(Set<int> values) {
  final sorted = values.toList()..sort();
  return sorted.isNotEmpty && sorted.last - sorted.first + 1 == sorted.length;
}

String _weeksSummary(Set<int> selected) {
  if (selected.isEmpty) return '未选择';
  final weeks = selected.toList()..sort();
  if (weeks.length >= 2 &&
      List.generate(
        weeks.length,
        (i) => weeks.first + i * 2,
      ).asMap().entries.every((entry) => weeks[entry.key] == entry.value)) {
    final parity = weeks.first.isOdd ? '单周' : '双周';
    return '第${weeks.first}–${weeks.last}周 · $parity';
  }
  final ranges = <String>[];
  var first = weeks.first;
  var last = first;
  for (final week in weeks.skip(1)) {
    if (week != last + 1) {
      ranges.add(first == last ? '$first' : '$first–$last');
      first = week;
    }
    last = week;
  }
  ranges.add(first == last ? '$first' : '$first–$last');
  return '第${ranges.join('、')}周';
}

Future<Set<int>?> _pickTeachingWeeks(
  BuildContext context,
  int count,
  Set<int> selected,
) {
  final draft = {...selected};
  final all = List.generate(count, (i) => i + 1);
  var choosingRange = false;
  int? rangeStart;
  return showDialog<Set<int>>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        scrollable: true,
        title: const Text('选择教学周'),
        content: SizedBox(
          width: 335,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                children: [
                  for (final (label, values) in [
                    ('全选', all),
                    ('单周', all.where((n) => n.isOdd)),
                    ('双周', all.where((n) => n.isEven)),
                    ('清除', const <int>[]),
                  ])
                    TextButton(
                      onPressed: () => update(() {
                        draft.clear();
                        draft.addAll(values);
                      }),
                      child: Text(label),
                    ),
                ],
              ),
              TextButton(
                onPressed: () => update(() {
                  choosingRange = !choosingRange;
                  rangeStart = null;
                }),
                child: Text(
                  choosingRange
                      ? rangeStart == null
                            ? '选择起始周'
                            : '从第 $rangeStart 周起 · 选择结束周'
                      : '选择连续范围',
                ),
              ),
              Wrap(
                spacing: 6,
                children: [
                  for (final week in all)
                    FilterChip(
                      label: Text('$week'),
                      selected: draft.contains(week),
                      showCheckmark: false,
                      onSelected: (on) => update(() {
                        if (!choosingRange) {
                          on ? draft.add(week) : draft.remove(week);
                        } else if (rangeStart case final start?) {
                          final low = start < week ? start : week;
                          final high = start < week ? week : start;
                          draft
                            ..clear()
                            ..addAll(all.where((n) => n >= low && n <= high));
                          rangeStart = null;
                          choosingRange = false;
                        } else {
                          rangeStart = week;
                        }
                      }),
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: draft.isEmpty
                ? null
                : () => Navigator.pop(dialog, draft),
            child: const Text('确定'),
          ),
        ],
      ),
    ),
  );
}

Future<(int, int, int)?> _pickPeriods(
  BuildContext context,
  int weekday,
  int first,
  int last,
  int maxPeriod, {
  Map<int, LessonTime> reference = const {},
  required bool showWeekday,
  required bool showPeriods,
}) async {
  final maximum = maxPeriod < last ? last : maxPeriod;
  final days = FixedExtentScrollController(initialItem: weekday - 1);
  final starts = FixedExtentScrollController(initialItem: first - 1);
  final ends = FixedExtentScrollController(initialItem: last - 1);
  Widget wheel(
    String label,
    FixedExtentScrollController controller,
    List<String> options, {
    ValueChanged<int>? onChanged,
  }) => Expanded(
    child: Column(
      children: [
        Text(label, textAlign: TextAlign.center),
        SizedBox(
          height: 150,
          child: Semantics(
            label: label,
            child: CupertinoPicker(
              scrollController: controller,
              itemExtent: 38,
              onSelectedItemChanged: onChanged ?? (_) {},
              children: [
                for (final option in options)
                  Center(
                    child: Text(
                      option,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontFamily:
                            Theme.of(
                              context,
                            ).textTheme.bodyMedium?.fontFamily ??
                            'Roboto',
                        fontSize: 16,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
  bool adjustingEnd = false;
  void alignEnd(int selectedStart, int selectedEnd) {
    if (adjustingEnd || !ends.hasClients || selectedEnd >= selectedStart) {
      return;
    }
    adjustingEnd = true;
    ends
        .animateToItem(
          selectedStart,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
        )
        .whenComplete(() => adjustingEnd = false);
  }

  try {
    return await showDialog<(int, int, int)>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(showPeriods ? '选择星期与节次' : '选择星期'),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
        content: SizedBox(
          width: 350,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (showWeekday)
                    wheel('星期', days, weekdayLabels.values.toList()),
                  if (showPeriods) ...[
                    wheel(
                      '起始节次',
                      starts,
                      List.generate(maximum, (i) => '${i + 1} 节'),
                      onChanged: (index) => alignEnd(
                        index,
                        ends.hasClients ? ends.selectedItem : last - 1,
                      ),
                    ),
                    wheel(
                      '结束节次',
                      ends,
                      List.generate(maximum, (i) => '${i + 1} 节'),
                      onChanged: (index) => alignEnd(
                        starts.hasClients ? starts.selectedItem : first - 1,
                        index,
                      ),
                    ),
                  ],
                ],
              ),
              if (showPeriods && reference.isNotEmpty)
                SizedBox(
                  height: 76,
                  child: ListView(
                    children: [
                      for (final entry in reference.entries)
                        Text(
                          '第 ${entry.key} 节 · ${clockLabel(entry.value.first!)}–${clockLabel(entry.value.last!)}',
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final from = showPeriods ? starts.selectedItem + 1 : first;
              final end = showPeriods ? ends.selectedItem + 1 : last;
              final to = end < from ? from : end;
              Navigator.pop(dialog, (
                showWeekday ? days.selectedItem + 1 : weekday,
                from,
                to,
              ));
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  } finally {
    days.dispose();
    starts.dispose();
    ends.dispose();
  }
}

Future<void> confirmLessonCampus(
  BuildContext context,
  AcademicRepository repository,
  AcademicSnapshot snapshot,
  AcademicRecord<AcademicTerm> term,
  AcademicRecord<CoursePattern> pattern,
  EffectiveLesson lesson,
) => _edit(
  context,
  '确认上课校区',
  {'作用范围': ScopeKind.all},
  (form) {
    final campus = form.value<String>('校区');
    final clock = campus == null
        ? null
        : resolveCampusBells(
            snapshot,
            term.id,
            campus,
            lesson.date,
          )?.clockForPeriods(lesson.time);
    return [
      Text('${lesson.name} · ${patternLabel(pattern.data)}'),
      if (lesson.displayLocation case final location?) Text('教务地点 $location'),
      form.campus(snapshot, repository, blank: '请选择实际校区'),
      form.menu('作用范围', {
        ScopeKind.all: scopeKinds[ScopeKind.all]!,
        ScopeKind.single: scopeKinds[ScopeKind.single]!,
      }),
      const Text('确认后按所选校区的作息重新计算范围内的上课时间。'),
      if (campus != null)
        Text(
          clock == null
              ? '该校区当前作息缺少所需节次，请在确认后配置作息。'
              : '${civilKey(lesson.date)} · ${lessonTimeLabel(clock)}',
        ),
    ];
  },
  (form) async {
    final campus = form.value<String>('校区');
    if (campus == null) throw const FormatException('请选择实际上课校区。');
    final scope = form.value<ScopeKind>('作用范围')!;
    await repository.save(
      CourseAdjustment(
        type: AdjustmentKind.change,
        baseRevision: pattern.revision,
        baseCourseId: lesson.courseId,
        scope: AdjustmentScope(
          scope,
          date: scope == ScopeKind.single ? lesson.origin : null,
          instanceKey: scope == ScopeKind.single ? lesson.key : null,
        ),
        campus: campus,
      ),
      termId: term.id,
      parentId: pattern.id,
    );
  },
);

Future<void> editAdjustment(
  BuildContext context,
  AcademicRepository repo,
  AcademicRecord<AcademicTerm> term,
  AcademicRecord<CoursePattern> pattern, {
  EffectiveLesson? lesson,
  AcademicRecord<CourseAdjustment>? item,
  AdjustmentKind? initialAction,
  CourseAdjustment? staged,
  ValueChanged<CourseAdjustment>? onStage,
}) async {
  final snapshot = await repo.read();
  if (!context.mounted) return;
  final original = staged ?? item?.data;
  final dates = pattern.data.dates(term.data).toList();
  final origin = original?.scope.date ?? lesson?.origin;
  final anchor = origin != null && dates.contains(origin)
      ? origin
      : dates.firstOrNull;
  final time = original?.time;
  return _edit(
    context,
    item == null ? '调整上课安排' : '编辑个人修正',
    {
      '操作': initialAction ?? original?.type ?? AdjustmentKind.change,
      '作用范围':
          original?.scope.kind ??
          (onStage == null ? ScopeKind.single : ScopeKind.all),
      '原安排日期': anchor,
      '教学周': original?.scope.weeks.toSet() ?? <int>{},
      '调整至日期': original?.target,
      '调整至星期': original?.weekday,
      '项目或显示名称': original?.name,
      '校区': campusKey(original?.campus),
      '地点': original?.location,
      '授课教师': original?.teacher,
      '授课时间': time?.kind,
      '起始节次': time?.first,
      '结束节次': time?.last,
      if (time?.kind == LessonTimeKind.clock) ...{
        '开始时刻': time!.first,
        '结束时刻': time.last,
      },
    },
    (f) {
      final action = f.value<AdjustmentKind>('操作');
      final scope = f.value<ScopeKind>('作用范围');
      final edit =
          action == AdjustmentKind.change || action == AdjustmentKind.makeup;
      return [
        Text('原安排 · ${patternLabel(pattern.data)}'),
        f.menu('操作', adjustmentKinds),
        f.menu('作用范围', scopeKinds),
        if (scope == ScopeKind.single || scope == ScopeKind.onward)
          f.menu('原安排日期', {for (final day in dates) day: civilKey(day)}),
        if (scope == ScopeKind.weeks) f.weeks('教学周', term.data.weekCount),
        if (edit) ...[
          if (scope == ScopeKind.single)
            f.dateField(
              '调整至日期',
              clear: true,
              initial: lesson?.date ?? f.value('原安排日期'),
            )
          else
            f.menu(
              '调整至星期',
              weekdayLabels,
              blank: action == AdjustmentKind.makeup ? '选择补课所在星期' : '沿用星期',
            ),
          f.textField('项目或显示名称'),
          f.campus(snapshot, repo),
          f.textField(
            '地点',
            hint: '留空沿用原安排',
            history: InputHistoryRepository(repo.database),
            kind: InputKind.location,
          ),
          f.textField(
            '授课教师',
            hint: '留空沿用原安排',
            history: InputHistoryRepository(repo.database),
            kind: InputKind.teacher,
          ),
          ...f.lessonTime(allowUnchanged: true),
        ],
      ];
    },
    (f) async {
      final action = f.value<AdjustmentKind>('操作')!;
      final scope = f.value<ScopeKind>('作用范围')!;
      final edit =
          action == AdjustmentKind.change || action == AdjustmentKind.makeup;
      final date = scope == ScopeKind.single || scope == ScopeKind.onward
          ? f.value<DateTime>('原安排日期')
          : null;
      final adjustment = CourseAdjustment(
        type: action,
        baseRevision: pattern.revision,
        baseCourseId: pattern.parentId!,
        scope: AdjustmentScope(
          scope,
          date: date,
          weeks: scope == ScopeKind.weeks ? f.selectedWeeks('教学周') : const {},
          instanceKey: scope == ScopeKind.single && date == origin
              ? (original?.scope.instanceKey ?? lesson?.key)
              : null,
        ),
        target: edit && scope == ScopeKind.single ? f.value('调整至日期') : null,
        weekday: edit && scope != ScopeKind.single ? f.value('调整至星期') : null,
        name: edit ? f.optionalText('项目或显示名称') : null,
        campus: edit ? f.value('校区') : null,
        location: edit ? f.optionalText('地点') : null,
        teacher: edit ? f.optionalText('授课教师') : null,
        time: edit ? f.readLessonTime() : null,
      );
      if (onStage != null) {
        onStage(adjustment);
      } else {
        await repo.save(
          adjustment,
          termId: term.id,
          parentId: pattern.id,
          previous: item,
        );
      }
    },
  );
}

Future<void> _edit(
  BuildContext context,
  String title,
  Map<String, Object?> defaults,
  List<Widget> Function(_Fields) build,
  Future<void> Function(_Fields) save, {
  bool page = false,
}) {
  final editor = _AcademicEditor(
    title: title,
    defaults: defaults,
    fields: build,
    save: save,
    page: page,
  );
  if (page) {
    return Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => editor),
    );
  }
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => editor,
  );
}

class _AcademicEditor extends StatefulWidget {
  const _AcademicEditor({
    required this.title,
    required this.defaults,
    required this.fields,
    required this.save,
    required this.page,
  });
  final String title;
  final Map<String, Object?> defaults;
  final List<Widget> Function(_Fields) fields;
  final Future<void> Function(_Fields) save;
  final bool page;

  @override
  State<_AcademicEditor> createState() => _AcademicEditorState();
}

class _AcademicEditorState extends State<_AcademicEditor> {
  late final _Fields form;
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    form = _Fields(
      context,
      Map.of(widget.defaults),
      (change) => setState(change),
    );
  }

  @override
  void dispose() {
    for (final controller in form.controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.save(form);
      if (mounted) Navigator.pop(context);
    } on FormatException catch (exception) {
      if (mounted) setState(() => error = exception.message);
    } catch (_) {
      if (mounted) setState(() => error = '保存失败，请重试。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fields = IgnorePointer(
      ignoring: busy,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final field in widget.fields(form))
            Padding(padding: const EdgeInsets.only(bottom: 8), child: field),
          if (error case final message?)
            Text(
              message,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
    final save = FilledButton(
      onPressed: busy ? null : _submit,
      child: Text(busy ? '保存中' : '保存'),
    );
    return PopScope(
      canPop: !busy,
      child: widget.page
          ? Scaffold(
              appBar: AppBar(
                title: Text(widget.title),
                actions: [save, const SizedBox(width: 12)],
              ),
              body: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: fields,
                  ),
                ),
              ),
            )
          : AlertDialog(
              title: Text(widget.title),
              scrollable: true,
              content: SizedBox(width: 430, child: fields),
              actions: [
                TextButton(
                  onPressed: busy ? null : () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                save,
              ],
            ),
    );
  }
}

class _Fields {
  _Fields(this.context, this.values, this.change);
  final BuildContext context;
  final Map<String, Object?> values;
  final void Function(VoidCallback) change;
  final controllers = <String, TextEditingController>{};

  T? value<T>(String field) => values[field] as T?;
  String? optionalText(String field) {
    final text = (controllers[field]?.text ?? value<String>(field) ?? '')
        .trim();
    return text.isEmpty ? null : text;
  }

  String requiredText(String field) =>
      optionalText(field) ?? (throw FormatException('请填写$field。'));
  int number(String field) =>
      int.tryParse(requiredText(field)) ??
      (throw FormatException('$field 应为整数。'));
  DateTime day(String field) =>
      value<DateTime>(field) ?? (throw FormatException('请选择$field。'));
  DayRange get dates =>
      DayRange(day('开始日期'), value<DateTime>('结束日期') ?? day('开始日期'));

  Widget textField(
    String field, {
    String? hint,
    int lines = 1,
    bool numeric = false,
    bool isRequired = false,
    String? error,
    InputHistoryRepository? history,
    InputKind? kind,
    String? preferredCampus,
    bool compact = false,
    bool applyLocationCampus = true,
    Map<String, String> campuses = const {},
  }) {
    final controller = controllers.putIfAbsent(
      field,
      () => TextEditingController(text: value(field)),
    );
    return Padding(
      padding: EdgeInsets.only(
        bottom: compact ? FlowMetrics.compact : FlowMetrics.gap,
      ),
      child: TextField(
        controller: controller,
        decoration:
            editorDecoration(
              context,
              field,
              isRequired: isRequired,
              hint: hint,
              error: error,
              trailing: history == null || kind == null
                  ? null
                  : IconButton(
                      tooltip: '$field候选',
                      icon: const Icon(Icons.history_outlined),
                      onPressed: () async {
                        final picked = await pickInputHistory(
                          context,
                          history,
                          kind,
                          label: field,
                          campus: preferredCampus ?? value<String>('校区'),
                          campuses: campuses,
                        );
                        if (picked == null || !context.mounted) return;
                        change(() {
                          controller.text = picked.text;
                          if (applyLocationCampus &&
                              kind == InputKind.location &&
                              picked.campus != null) {
                            values['校区'] = picked.campus;
                          }
                        });
                      },
                    ),
            ).copyWith(
              contentPadding: compact
                  ? const EdgeInsets.symmetric(horizontal: 12, vertical: 9)
                  : null,
              suffixIconConstraints: compact
                  ? const BoxConstraints(minWidth: 44, minHeight: 44)
                  : null,
            ),
        minLines: 1,
        maxLines: lines,
        keyboardType: numeric
            ? const TextInputType.numberWithOptions(decimal: true)
            : null,
      ),
    );
  }

  Widget dateField(String field, {DateTime? initial, bool clear = false}) {
    final selected = value<DateTime>(field);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(field),
      subtitle: Text(selected == null ? '未设置' : civilKey(selected)),
      trailing: clear && selected != null
          ? IconButton(
              tooltip: '清除$field',
              icon: const Icon(Icons.close),
              onPressed: () => change(() => values[field] = null),
            )
          : const Icon(Icons.calendar_today_outlined),
      onTap: () async {
        final date = await pickAcademicDate(
          context,
          selected ?? initial ?? DateTime.now(),
          label: field,
        );
        if (date != null && context.mounted) change(() => values[field] = date);
      },
    );
  }

  Widget menu<T>(String field, Map<T, String> entries, {String? blank}) =>
      DropdownButtonFormField<T>(
        key: ValueKey((field, value<T>(field))),
        initialValue: value<T>(field),
        isExpanded: true,
        decoration: InputDecoration(labelText: field),
        hint: blank == null ? null : Text(blank),
        items: [
          if (blank != null) DropdownMenuItem<T>(child: Text(blank)),
          for (final entry in entries.entries)
            DropdownMenuItem<T>(
              value: entry.key,
              child: Text(entry.value, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (entry) => change(() {
          if (field == '添加节次' && entry is int) {
            value<Set<int>>('节次')!.add(entry);
          } else {
            values[field] = entry;
          }
        }),
      );

  Widget campus(
    AcademicSnapshot snapshot,
    AcademicRepository repository, {
    String blank = '未设置',
  }) {
    final options = <String, String>{
      ...snapshot.campusOptions,
      ...?value<Map<String, String>>('本次校区'),
    };
    final current = value<String>('校区');
    if (current != null) {
      options.putIfAbsent(current, () => snapshot.campusLabel(current)!);
    }
    return Row(
      children: [
        Expanded(child: menu('校区', options, blank: blank)),
        IconButton(
          tooltip: '新增校区',
          icon: const Icon(Icons.add),
          onPressed: () async {
            await addCampus(context, repository);
            if (!context.mounted) return;
            final refreshed = await repository.read();
            if (context.mounted) {
              change(() {
                values['本次校区'] = refreshed.campusOptions;
                final added = refreshed.campusOptions.keys
                    .where((key) => !options.containsKey(key))
                    .firstOrNull;
                if (added != null) values['校区'] = added;
              });
            }
          },
        ),
      ],
    );
  }

  Set<int> selectedWeeks(String field) {
    final selected = value<Set<int>>(field) ?? {};
    if (selected.isEmpty) throw const FormatException('请至少选择一个教学周。');
    return selected;
  }

  Widget weeks(String field, int count) {
    final selected = value<Set<int>>(field) ?? {};
    final all = List.generate(count, (i) => i + 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(field),
        Wrap(
          spacing: 4,
          children: [
            for (final (label, days) in [
              ('全选', all),
              ('单周', all.where((v) => v.isOdd)),
              ('双周', all.where((v) => v.isEven)),
              ('清除', <int>[]),
            ])
              TextButton(
                onPressed: () => change(() => values[field] = days.toSet()),
                child: Text(label),
              ),
          ],
        ),
        Wrap(
          spacing: 4,
          children: [
            for (final n in all)
              FilterChip(
                label: Text('$n'),
                selected: selected.contains(n),
                onSelected: (on) => change(
                  () => values[field] = {...selected}
                    ..remove(n)
                    ..addAll(on ? [n] : []),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget timeField(String field, {bool compact = false}) {
    final time = value<int>(field);
    return ListTile(
      dense: compact,
      contentPadding: EdgeInsets.zero,
      title: Text(field),
      subtitle: Text(time == null ? '未设置' : clockLabel(time)),
      trailing: time == null
          ? const Icon(Icons.schedule)
          : IconButton(
              tooltip: '清除$field',
              onPressed: () => change(() => values[field] = null),
              icon: const Icon(Icons.close),
            ),
      onTap: () async {
        final picked = await pickClock(context, time, field);
        if (picked != null && context.mounted) {
          change(() => values[field] = picked);
        }
      },
    );
  }

  LessonTime clockRange(String start, String end) {
    final first = value<int>(start);
    final last = value<int>(end);
    if (first == null || last == null || last <= first) {
      throw const FormatException('请选择开始和结束时刻，结束须晚于开始。');
    }
    return LessonTime.clock(first, last);
  }

  List<Widget> lessonTime({bool allowUnchanged = false}) => [
    menu('授课时间', timeKinds, blank: allowUnchanged ? '沿用时间' : null),
    if (value('授课时间') == LessonTimeKind.periods) ...[
      for (final field in ['起始节次', '结束节次'])
        menu(field, {for (var n = 1; n <= 99; n++) n: '第 $n 节'}),
    ],
    if (value('授课时间') == LessonTimeKind.clock) ...[
      timeField('开始时刻'),
      timeField('结束时刻'),
    ],
  ];

  LessonTime? readLessonTime() => switch (value<LessonTimeKind>('授课时间')) {
    null => null,
    LessonTimeKind.unknown => const LessonTime.unknown(),
    LessonTimeKind.periods => LessonTime.periods(
      value<int>('起始节次') ?? (throw const FormatException('请选择起始节次。')),
      value<int>('结束节次') ?? (throw const FormatException('请选择结束节次。')),
    ),
    LessonTimeKind.clock => clockRange('开始时刻', '结束时刻'),
  };
}
