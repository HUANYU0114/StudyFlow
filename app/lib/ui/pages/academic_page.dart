import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/academic_repository.dart';
import '../../domain/academic.dart';
import '../../domain/academic_projection.dart';
import '../../domain/demo_identity.dart';
import '../../domain/item_timing.dart';
import '../../domain/item_colors.dart';
import '../calendar/week_timetable.dart';
import '../../domain/local_item.dart';
import '../../domain/timetable_display.dart';
import '../design/components.dart';
import '../design/theme.dart';
import 'academic_editors.dart';
import 'calendar_preferences.dart';
import 'timetable_appearance_editor.dart';

enum CalendarManagement { terms, courses, bells, school }

Future<AcademicRecord<AcademicTerm>?> pickBrowsingTerm(
  BuildContext context,
  AcademicSnapshot snapshot,
  String? current,
) {
  final terms = snapshot.of<AcademicTerm>().toList()
    ..sort((a, b) => b.data.dates.first.compareTo(a.data.dates.first));
  return showDialog<AcademicRecord<AcademicTerm>>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: const Text('浏览学期'),
      children: [
        if (terms.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('请先在日历设置新增学期。'),
          ),
        for (final term in terms)
          ListTile(
            key: ValueKey('choose-term-${term.id}'),
            title: Text(snapshot.termLabel(term)),
            subtitle: Text(dateSpan(term.data.dates)),
            trailing: term.id == current ? const Icon(Icons.check) : null,
            onTap: () => Navigator.pop(dialog, term),
          ),
      ],
    ),
  );
}

class CalendarSettingsPage extends ConsumerWidget {
  const CalendarSettingsPage({
    super.key,
    required this.date,
    required this.now,
    this.termId,
  });
  final DateTime date;
  final DateTime now;
  final String? termId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(academicSnapshotProvider).asData?.value;
    final repository = ref.read(academicRepositoryProvider);
    final term =
        snapshot?.read<AcademicTerm>(snapshot.preferences.browsingTermId) ??
        snapshot?.read<AcademicTerm>(termId) ??
        (snapshot == null ? null : AcademicContext(snapshot, now).browsing);
    final browsingDate = term == null
        ? date
        : browsingDateFor(term.data, date, now);
    final current = snapshot == null
        ? null
        : AcademicContext(snapshot, now).active;
    Future<void> selectTerm() async {
      final picked = await pickBrowsingTerm(context, snapshot!, term?.id);
      if (picked != null && context.mounted) {
        await _run(
          context,
          () => repository.setBrowsing(picked.id, today: now),
        );
      }
    }

    final preferences = snapshot?.preferences;
    final displayState = ref.watch(timetableDisplayProvider);
    final items =
        ref.watch(localItemsProvider).valueOrNull ?? const <LocalItem>[];
    final display = displayState.valueOrNull ?? const TimetableDisplay();
    final canSaveDisplay =
        snapshot != null && displayState.hasValue && !displayState.isLoading;
    Widget heading(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 4),
      child: Text(title, style: Theme.of(context).textTheme.titleSmall),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('课表与日历')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            children: [
              heading('学期与课表'),
              if (snapshot != null)
                ListTile(
                  key: const ValueKey('calendar-settings-browse-term'),
                  leading: const Icon(Icons.calendar_today),
                  title: const Text('选择课表'),
                  subtitle: Text(
                    term == null ? '按日期浏览' : snapshot.termLabel(term),
                  ),
                  trailing: const Icon(Icons.swap_horiz),
                  onTap: selectTerm,
                ),
              if (snapshot != null)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.info_outline),
                  title: const Text('生效课表（只读）'),
                  subtitle: Text(
                    current == null ? '非教学期' : snapshot.termLabel(current),
                  ),
                ),
              if (term != null)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('编辑浏览学期'),
                  subtitle: Text(
                    '首教学周 ${civilKey(term.data.firstWeek)} · '
                    '${term.data.weekOf(browsingDate) == null ? '非教学周' : '第 ${term.data.weekOf(browsingDate)} 周'}'
                    ' / 共 ${term.data.weekCount} 周',
                  ),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => editTerm(
                    context,
                    repository,
                    snapshot!,
                    browsingDate,
                    item: term,
                  ),
                ),
              for (final (section, title, icon) in [
                (CalendarManagement.terms, '学期管理', Icons.date_range_outlined),
                (CalendarManagement.courses, '课程管理', Icons.school_outlined),
                (CalendarManagement.bells, '校区与作息', Icons.schedule_outlined),
                (
                  CalendarManagement.school,
                  '校历与特殊日期',
                  Icons.event_note_outlined,
                ),
              ])
                ListTile(
                  dense: true,
                  title: Text(title),
                  leading: Icon(icon),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          AcademicPlannerPage(section: section, title: title),
                    ),
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.cake_outlined),
                title: const Text('个人纪念日'),
                subtitle: const Text('自定义节日、生日及纪念日'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => _PersonalDatesPage(date: date),
                  ),
                ),
              ),
              const Divider(),
              heading('日历外观'),
              ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: const Text('课表显示'),
                subtitle: const Text('视图、卡片样式与背景'),
                trailing: const Icon(Icons.chevron_right),
                onTap: canSaveDisplay
                    ? () async {
                        await editTimetableAppearance(
                          context,
                          display.copyWith(
                            density:
                                display.density ??
                                preferences?.timelineDensity ??
                                63,
                          ),
                          save: (draft) => ref
                              .read(timetableDisplayProvider.notifier)
                              .save(draft),
                          preview: (draft) {
                            final first = shiftDay(
                              browsingDate,
                              1 - browsingDate.weekday,
                            );
                            final range = DayRange(first, shiftDay(first, 6));
                            final entries = CalendarQuery(snapshot, items)
                                .query(
                                  range,
                                  courseTermId: term?.id,
                                  includeCourses: term != null,
                                );
                            return WeekTimetable(
                              range: range,
                              now: now,
                              selected: browsingDate,
                              density: draft.density ?? 63,
                              periods: calendarReferencePeriods(
                                snapshot,
                                term?.id,
                                browsingDate,
                              ),
                              display: draft,
                              entries: entries,
                              labelsOn: (_) => const [],
                              tint: (context, entry) {
                                if (entry.kind == CalendarBusinessKind.exam) {
                                  return context.flow.urgent;
                                }
                                if (entry.lesson case final lesson?) {
                                  return Color(
                                    lesson.color ??
                                        stableItemColor(lesson.courseId),
                                  );
                                }
                                final item = entry.local?.item;
                                final color = item == null
                                    ? null
                                    : localItemColor(item, snapshot);
                                return color == null
                                    ? context.flow.positive
                                    : Color(color);
                              },
                              summary: (entry) =>
                                  entry.lesson?.displayLocation ??
                                  entry.local?.item.displayLocation ??
                                  '',
                              open: (_) {},
                              select: (_) {},
                              step: (_) {},
                              topMinute: null,
                              onTopMinute: (_) {},
                            );
                          },
                        );
                      }
                    : null,
              ),
              if (displayState.hasError)
                ListTile(
                  title: const Text('课表显示设置加载失败'),
                  trailing: TextButton(
                    onPressed: () => ref.invalidate(timetableDisplayProvider),
                    child: const Text('重试'),
                  ),
                ),
              const Divider(),
              heading('日历内容'),
              ListTile(
                dense: true,
                title: const Text('事项筛选'),
                leading: const Icon(Icons.filter_list),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final current = await repository.read();
                  if (!context.mounted) return;
                  final filters = await pickCalendarFilters(
                    context,
                    calendarFilters(current.preferences),
                  );
                  if (context.mounted && filters != null) {
                    await _run(
                      context,
                      () => repository.saveCalendarDisplay(
                        filters: filters.toList(),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AcademicPlannerPage extends ConsumerWidget {
  const AcademicPlannerPage({
    super.key,
    required this.section,
    required this.title,
  });
  final CalendarManagement section;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(
      child: ref
          .watch(academicSnapshotProvider)
          .when(
            loading: () =>
                const StatePanel(kind: StateKind.loading, title: '正在读取课表'),
            error: (_, _) => StatePanel(
              kind: StateKind.error,
              title: '读取课表失败',
              action: TextButton(
                onPressed: () => ref.invalidate(academicSnapshotProvider),
                child: const Text('重试'),
              ),
            ),
            data: (snapshot) {
              final now = DateTime.now();
              final academic = AcademicContext(snapshot, now);
              final browsing = academic.browsing;
              final terms = snapshot.of<AcademicTerm>().toList()
                ..sort(
                  (a, b) => b.data.dates.first.compareTo(a.data.dates.first),
                );
              final repository = ref.read(academicRepositoryProvider);
              return _PageList(
                children: [
                  _TermHeader(
                    terms: terms,
                    academic: academic,
                    snapshot: snapshot,
                    repository: repository,
                    now: now,
                    section: section,
                  ),
                  if (section == CalendarManagement.bells)
                    TextButton.icon(
                      onPressed: () => addCampus(context, repository),
                      icon: const Icon(Icons.add),
                      label: const Text('新增校区'),
                    ),
                  if (browsing == null) ...[
                    if (section == CalendarManagement.bells)
                      _BuiltInBells(repository: repository),
                    const StatePanel(kind: StateKind.empty, title: '请先新增学期'),
                  ] else
                    switch (section) {
                      CalendarManagement.terms => const SizedBox.shrink(),
                      CalendarManagement.courses => _Courses(
                        snapshot: snapshot,
                        term: browsing,
                        repository: repository,
                      ),
                      CalendarManagement.bells => _Bells(
                        snapshot: snapshot,
                        term: browsing,
                        repository: repository,
                      ),
                      CalendarManagement.school => _SchoolCalendar(
                        snapshot: snapshot,
                        term: browsing,
                        repository: repository,
                      ),
                    },
                ],
              );
            },
          ),
    ),
  );
}

class _PageList extends StatelessWidget {
  const _PageList({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    padding: const EdgeInsets.all(14),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 850),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

class _TermHeader extends StatelessWidget {
  const _TermHeader({
    required this.terms,
    required this.academic,
    required this.snapshot,
    required this.repository,
    required this.now,
    required this.section,
  });
  final List<AcademicRecord<AcademicTerm>> terms;
  final AcademicContext academic;
  final AcademicSnapshot snapshot;
  final AcademicRepository repository;
  final DateTime now;
  final CalendarManagement section;

  Future<void> _remove(
    BuildContext context,
    AcademicRecord<AcademicTerm> term,
    AcademicRemovalScope scope,
  ) => _run(context, () async {
    final impact = await repository.previewRemoval(term.id, scope);
    if (!context.mounted) return;
    final wholeTerm = scope == AcademicRemovalScope.term;
    final name = wholeTerm ? '学期' : '课表';
    await _confirm(
      context,
      '删除自定义$name？',
      () => repository.applyRemoval(impact, now),
      message: [
        snapshot.termLabel(term),
        '${impact.count(AcademicKind.course)} 门课程、'
            '${impact.count(AcademicKind.pattern)} 组排课、'
            '${impact.count(AcademicKind.adjustment) + impact.count(AcademicKind.courseOverlay)} 条调整或个人修正将删除。',
        if (wholeTerm)
          '${impact.count(AcademicKind.mark)} 条校历标记、'
              '${impact.count(AcademicKind.schoolRule)} 条校历规则、'
              '${impact.count(AcademicKind.bells)} 套作息将删除。'
        else
          '学期、校历和作息将保留。',
        '保留考试、日程与待办，解除 ${impact.linkedItems} 条事项的课程关联。',
      ].join('\n'),
    );
  });

  @override
  Widget build(BuildContext context) {
    final actual = academic.active;
    final activeWeek = actual?.data.weekOf(civilDay(now));
    final browse = academic.browsing;
    final currentText = actual == null
        ? academic.breakMark?.name ?? '非教学期'
        : '${snapshot.termLabel(actual)} · ${activeWeek == null ? '非教学周' : '第 $activeWeek 周'}';
    if (section != CalendarManagement.terms) {
      return Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          leading: const Icon(Icons.layers_outlined),
          title: Text(browse == null ? '选择浏览学期' : snapshot.termLabel(browse)),
          subtitle: const Text('浏览学期'),
          trailing: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (section == CalendarManagement.courses &&
                  browse != null &&
                  !isDemoRecord(browse.id) &&
                  browse.source == ItemSource.manual &&
                  !snapshot
                      .of<AcademicData>(termId: browse.id)
                      .any((record) => record.source == ItemSource.official))
                IconButton(
                  tooltip: '删除自定义课表',
                  onPressed: () =>
                      _remove(context, browse, AcademicRemovalScope.timetable),
                  icon: Icon(Icons.delete_outline, color: context.flow.urgent),
                ),
              const Icon(Icons.expand_more_rounded),
            ],
          ),
          onTap: () async {
            final selected = await pickBrowsingTerm(
              context,
              snapshot,
              browse?.id,
            );
            if (selected != null && context.mounted) {
              _run(
                context,
                () => repository.setBrowsing(selected.id, today: now),
              );
            }
          },
        ),
      );
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('生效课表 · $currentText'),
            if (academic.officialLatest case final latest?)
              Text('教务最新学期 · ${snapshot.termLabel(latest)}'),
            if (academic.candidates.length > 1)
              PopupMenuButton<String>(
                tooltip: '确认当前学期',
                onSelected: (id) =>
                    _run(context, () => repository.confirmCurrent(id, now)),
                itemBuilder: (_) => [
                  for (final term in academic.candidates)
                    PopupMenuItem(
                      value: term.id,
                      child: Text(snapshot.termLabel(term)),
                    ),
                ],
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('确认当前学期'),
                ),
              ),
            if (terms.isNotEmpty) ...[
              const SizedBox(height: 8),
              InputDecorator(
                decoration: const InputDecoration(labelText: '浏览学期'),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    key: const ValueKey('browse-term'),
                    isExpanded: true,
                    value: browse?.id,
                    items: [
                      for (final term in terms)
                        DropdownMenuItem(
                          value: term.id,
                          child: Text(
                            snapshot.termLabel(term),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (id) {
                      if (id != null) {
                        _run(
                          context,
                          () => repository.setBrowsing(id, today: now),
                        );
                      }
                    },
                  ),
                ),
              ),
              if (browse != null)
                Text(
                  '${dateSpan(browse.data.dates)} · ${browse.data.weekCount} 个教学周',
                ),
            ],
            const SizedBox(height: 5),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: () => editTerm(context, repository, snapshot, now),
                  child: const Text('新增学期'),
                ),
                if (browse != null)
                  TextButton(
                    onPressed: () => editTerm(
                      context,
                      repository,
                      snapshot,
                      now,
                      item: browse,
                    ),
                    child: const Text('编辑学期'),
                  ),
                if (browse != null &&
                    !isDemoRecord(browse.id) &&
                    browse.source == ItemSource.manual &&
                    !snapshot
                        .of<AcademicData>(termId: browse.id)
                        .any(
                          (record) => record.source == ItemSource.official,
                        ) &&
                    (section == CalendarManagement.terms ||
                        section == CalendarManagement.courses))
                  TextButton(
                    onPressed: () => _remove(
                      context,
                      browse,
                      section == CalendarManagement.terms
                          ? AcademicRemovalScope.term
                          : AcademicRemovalScope.timetable,
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    child: Text(
                      section == CalendarManagement.terms
                          ? '删除自定义学期'
                          : '删除自定义课表',
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Courses extends StatelessWidget {
  const _Courses({
    required this.snapshot,
    required this.term,
    required this.repository,
  });
  final AcademicSnapshot snapshot;
  final AcademicRecord<AcademicTerm> term;
  final AcademicRepository repository;

  @override
  Widget build(BuildContext context) {
    final projection = CourseProjection(snapshot);
    final courses = projection.catalog(term.id)
      ..sort(
        (a, b) =>
            projection.details(a).name.compareTo(projection.details(b).name),
      );
    final conflicts = projection.conflicts(termId: term.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Group(
          title: '课程修读记录',
          action: TextButton(
            onPressed: () => editCourse(context, repository, snapshot, term),
            child: const Text('新增课程'),
          ),
          children: [
            if (courses.isEmpty)
              const StatePanel(kind: StateKind.empty, title: '暂无课程'),
            for (final course in courses)
              ListTile(
                title: Text(projection.displayName(course)),
                subtitle: Text(
                  [
                    course.source == ItemSource.official ? '官方原始资料' : '手动课程',
                    '${snapshot.of<CoursePattern>(parentId: course.id).length} 组安排',
                    if (projection.isHidden(course)) '已取消显示',
                  ].join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CoursePage(courseId: course.id),
                  ),
                ),
              ),
          ],
        ),
        if (conflicts.isNotEmpty)
          _Group(
            title: '待核对的个人修正',
            children: [
              for (final conflict in conflicts)
                ListTile(
                  title: Text(_correctionTitle(snapshot, conflict.correction)),
                  subtitle: Text(switch (conflict.reason) {
                    CorrectionIssue.sourceMissing => '原课程或安排已不存在，修正已保留',
                    CorrectionIssue.sourceChanged => '原数据有更新，匹配到的修正仍生效',
                    CorrectionIssue.noMatchingInstance => '原安排中已无匹配日期，修正已保留',
                  }),
                  trailing: IconButton(
                    tooltip: '移除此修正',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _confirm(
                      context,
                      '移除此修正？',
                      () => repository.remove(conflict.correction),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

String _correctionTitle(AcademicSnapshot snapshot, AcademicRecord record) {
  final data = record.data;
  if (data is CourseOverlay) return data.details.name;
  if (data is CoursePattern) {
    final owner = snapshot.read<CourseDetails>(
      record.parentId,
      includeDeleted: true,
    );
    return '${owner?.data.name ?? '课程'} · 个人新增安排 · ${patternLabel(data)}';
  }
  final adjustment = data as CourseAdjustment;
  final course = snapshot.read<CourseDetails>(
    adjustment.baseCourseId,
    includeDeleted: true,
  );
  return [
    course?.data.name ?? '课程安排',
    adjustment.name ?? adjustmentKinds[adjustment.type]!,
    scopeLabel(adjustment.scope),
  ].join(' · ');
}

class CoursePage extends ConsumerWidget {
  const CoursePage({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('课程详情')),
    body: SafeArea(
      child: ref
          .watch(academicSnapshotProvider)
          .when(
            loading: () =>
                const StatePanel(kind: StateKind.loading, title: '正在读取课程'),
            error: (_, _) =>
                const StatePanel(kind: StateKind.error, title: '读取课程失败'),
            data: (snapshot) {
              final course = snapshot.read<CourseDetails>(courseId);
              final term = snapshot.read<AcademicTerm>(course?.termId);
              if (course == null || term == null) {
                return const StatePanel(kind: StateKind.empty, title: '课程已移除');
              }
              final repository = ref.read(academicRepositoryProvider);
              final projection = CourseProjection(snapshot);
              final display = projection.details(course);
              final overlay = snapshot
                  .of<CourseOverlay>(parentId: course.id)
                  .firstOrNull;
              final official = course.source == ItemSource.official;
              final patterns =
                  snapshot.of<CoursePattern>(parentId: course.id).toList()
                    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
              final campusPending = <String, EffectiveLesson>{};
              for (final lesson in projection.query(
                term.data.dates,
                courseId: course.id,
                termId: term.id,
              )) {
                if (lesson.needsCampusConfirmation) {
                  campusPending.putIfAbsent(lesson.patternId, () => lesson);
                }
              }
              return _PageList(
                children: [
                  _Group(
                    title: projection.displayName(course),
                    children: [
                      ListTile(
                        title: Text(snapshot.termLabel(term)),
                        subtitle: Text(_courseSummary(display, snapshot)),
                      ),
                      if (official && overlay != null)
                        ExpansionTile(
                          title: const Text('官方原始资料'),
                          children: [
                            ListTile(
                              title: Text(course.data.name),
                              subtitle: Text(
                                _courseSummary(course.data, snapshot),
                              ),
                            ),
                          ],
                        ),
                      for (final alias in projection.aliases(course))
                        ListTile(
                          title: const Text('同一课程的历史来源'),
                          subtitle: Text(
                            '${alias.data.name} · ${alias.data.code ?? '代码未知'}',
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => CoursePage(courseId: alias.id),
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Wrap(
                          spacing: 8,
                          children: [
                            TextButton(
                              onPressed: () => editCourse(
                                context,
                                repository,
                                snapshot,
                                term,
                                item: course,
                              ),
                              child: const Text('编辑课程'),
                            ),
                            if (official) ...[
                              if (overlay?.data.hidden != true)
                                TextButton(
                                  onPressed: () => _confirm(
                                    context,
                                    '取消显示这门课程？',
                                    () async {
                                      await repository.save(
                                        CourseOverlay(
                                          display,
                                          baseRevision: course.revision,
                                          hidden: true,
                                          fields:
                                              overlay?.data.fields ?? const {},
                                        ),
                                        termId: term.id,
                                        parentId: course.id,
                                        previous: overlay,
                                      );
                                    },
                                  ),
                                  child: const Text('取消课程'),
                                ),
                              if (overlay != null)
                                TextButton(
                                  onPressed: () => _confirm(
                                    context,
                                    '恢复官方课程原始资料？',
                                    () => repository.remove(overlay),
                                  ),
                                  child: const Text('恢复官方课程'),
                                ),
                            ] else
                              TextButton(
                                onPressed: () => _confirm(
                                  context,
                                  '删除这门课程及其显示？',
                                  () => repository.remove(course),
                                ),
                                child: const Text('删除课程'),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  _Group(
                    title: '上课安排',
                    action: TextButton(
                      onPressed: () =>
                          addPattern(context, repository, term, course),
                      child: const Text('新增安排'),
                    ),
                    children: [
                      if (patterns.isEmpty)
                        const StatePanel(
                          kind: StateKind.empty,
                          title: '暂无上课安排',
                        ),
                      for (final pattern in patterns)
                        _PatternPanel(
                          pattern: pattern,
                          term: term,
                          snapshot: snapshot,
                          repository: repository,
                          campusPending: campusPending[pattern.id],
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
    ),
  );
}

String _courseSummary(CourseDetails details, AcademicSnapshot snapshot) => [
  if (details.code != null) '课程代码 ${details.code}',
  if (details.teacher != null) '教师 ${details.teacher}',
  if (details.credits != null) '${details.credits} 学分' else '学分待补充',
  for (final (key, label) in const [
    ('category', '课程类别'),
    ('property', '课程性质'),
    ('requirement', '修读类别'),
    ('department', '开课学院'),
    ('examMode', '考试方式'),
    ('campusCode', '校区代码'),
  ])
    if (details.officialInfo[key] case final value?) '$label $value',
  if (details.officialInfo['fixedSchedule'] == 'no') '无固定排课',
  if (snapshot.campusLabel(details.campus) case final campus?) '校区 $campus',
  if (details.location != null) '地点 ${details.location}',
  ?details.notes,
].join(' · ');

class _PatternPanel extends StatelessWidget {
  const _PatternPanel({
    required this.pattern,
    required this.term,
    required this.snapshot,
    required this.repository,
    this.campusPending,
  });
  final AcademicRecord<CoursePattern> pattern;
  final AcademicRecord<AcademicTerm> term;
  final AcademicSnapshot snapshot;
  final AcademicRepository repository;
  final EffectiveLesson? campusPending;

  @override
  Widget build(BuildContext context) {
    final adjustments =
        snapshot.of<CourseAdjustment>(parentId: pattern.id).toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return ExpansionTile(
      title: Text(patternLabel(pattern.data)),
      subtitle: Text(
        [
          lessonTimeLabel(pattern.data.time),
          ?(pattern.source == ItemSource.official
              ? courseDisplayLocation(
                  pattern.data.location,
                  officialRoom: pattern.data.officialRoom,
                )
              : pattern.data.location),
          ?pattern.data.teacher,
          if (pattern.data.lessonCode case final code?) '课序 $code',
          pattern.source == ItemSource.official ? '官方安排' : '手动安排',
          if (campusPending?.timeIssue case final issue?) issue.label,
          if (campusPending?.usesDefaultCampus ?? false) '使用默认校区',
          if (adjustments.isNotEmpty) '${adjustments.length} 条修正',
        ].join(' · '),
      ),
      children: [
        Wrap(
          spacing: 8,
          children: [
            if (campusPending case final lesson?)
              FilledButton.tonal(
                onPressed: () => confirmLessonCampus(
                  context,
                  repository,
                  snapshot,
                  term,
                  pattern,
                  lesson,
                ),
                child: const Text('确认上课校区'),
              ),
            FilledButton.tonal(
              onPressed: () =>
                  editAdjustment(context, repository, term, pattern),
              child: const Text('调整安排'),
            ),
            if (pattern.source == ItemSource.manual)
              TextButton(
                onPressed: () => _confirm(
                  context,
                  '删除整组上课安排？',
                  () => repository.remove(pattern),
                ),
                child: const Text('删除整组安排'),
              ),
          ],
        ),
        for (final change in adjustments)
          ListTile(
            title: Text(adjustmentKinds[change.data.type]!),
            subtitle: Text(
              [
                scopeLabel(change.data.scope),
                ?change.data.name,
                ?snapshot.campusLabel(change.data.campus),
                ?change.data.location,
                if (change.data.target case final day?) '调整至 ${civilKey(day)}',
                if (change.data.time case final time?) lessonTimeLabel(time),
              ].join(' · '),
            ),
            onTap: () => editAdjustment(
              context,
              repository,
              term,
              pattern,
              item: change,
            ),
            trailing: IconButton(
              tooltip: '移除此修正',
              icon: const Icon(Icons.undo_rounded),
              onPressed: () =>
                  _confirm(context, '移除此修正？', () => repository.remove(change)),
            ),
          ),
      ],
    );
  }
}

class _SchoolCalendar extends StatelessWidget {
  const _SchoolCalendar({
    required this.snapshot,
    required this.term,
    required this.repository,
  });
  final AcademicSnapshot snapshot;
  final AcademicRecord<AcademicTerm> term;
  final AcademicRepository repository;

  @override
  Widget build(BuildContext context) {
    final marks = snapshot.of<CalendarMark>(termId: term.id).toList()
      ..sort((a, b) => a.data.dates.first.compareTo(b.data.dates.first));
    final rules = snapshot.of<SchoolRule>(termId: term.id).toList()
      ..sort((a, b) => a.data.date.compareTo(b.data.date));
    return Column(
      children: [
        _Group(
          title: '日期标记',
          action: TextButton(
            onPressed: () => editMark(context, repository, term),
            child: const Text('新增标记'),
          ),
          children: [
            if (marks.isEmpty)
              const StatePanel(kind: StateKind.empty, title: '暂无日期标记'),
            for (final mark in marks)
              ListTile(
                title: Text(mark.data.name),
                subtitle: Text(
                  [
                    if (mark.data.type != CalendarMarkKind.festival)
                      markKinds[mark.data.type]!,
                    dateSpan(mark.data.dates),
                  ].join(' · '),
                ),
                onTap: () => editMark(context, repository, term, item: mark),
                trailing: IconButton(
                  tooltip: '删除标记',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _confirm(
                    context,
                    '删除日期标记？',
                    () => repository.remove(mark),
                  ),
                ),
              ),
          ],
        ),
        _Group(
          title: '学校调停补课',
          action: TextButton(
            onPressed: () => editSchoolRule(context, repository, term),
            child: const Text('新增规则'),
          ),
          children: [
            if (rules.isEmpty)
              const StatePanel(kind: StateKind.empty, title: '暂无学校规则'),
            for (final rule in rules)
              ListTile(
                title: Text(schoolRuleKinds[rule.data.type]!),
                subtitle: Text(
                  [
                    civilKey(rule.data.date),
                    if (rule.data.target case final day?)
                      '调整至 ${civilKey(day)}',
                    ?rule.data.note,
                  ].join(' · '),
                ),
                onTap: () =>
                    editSchoolRule(context, repository, term, item: rule),
                trailing: IconButton(
                  tooltip: '删除规则',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _confirm(
                    context,
                    '删除学校规则？',
                    () => repository.remove(rule),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Bells extends StatelessWidget {
  const _Bells({
    required this.snapshot,
    required this.term,
    required this.repository,
  });
  final AcademicSnapshot snapshot;
  final AcademicRecord<AcademicTerm> term;
  final AcademicRepository repository;

  @override
  Widget build(BuildContext context) {
    final profiles = snapshot.of<CampusBells>(termId: term.id).toList()
      ..sort((a, b) {
        final campus = a.data.campus.compareTo(b.data.campus);
        if (campus != 0) return campus;
        final date = b.data.dates.first.compareTo(a.data.dates.first);
        return date != 0 ? date : b.updatedAt.compareTo(a.updatedAt);
      });
    final labels = {
      changAnCampus: '长安校区',
      friendshipCampus: '友谊校区',
      for (final profile in profiles)
        profile.data.campus:
            snapshot.campusLabel(profile.data.campus) ?? profile.data.campus,
    };
    final prefs = snapshot.preferences;
    Widget choose({
      required String title,
      required String selected,
      required ValueChanged<String> onChanged,
    }) => ListTile(
      title: Text(title),
      trailing: DropdownButton<String>(
        value: labels.containsKey(selected) ? selected : changAnCampus,
        items: [
          for (final label in labels.entries)
            DropdownMenuItem(value: label.key, child: Text(label.value)),
        ],
        onChanged: (value) {
          if (value != null) onChanged(value);
        },
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Group(
          title: '本学期作息',
          children: [
            choose(
              title: '新课程默认作息',
              selected: prefs.defaultTimetable(term.id),
              onChanged: (value) => _run(
                context,
                () => repository.saveCalendarDisplay(
                  timetableTerm: term.id,
                  termDefaultTimetable: value,
                ),
              ),
            ),
            choose(
              title: '节次栏参考作息',
              selected:
                  prefs.referenceTimetables[term.id] ??
                  (prefs.referenceCampus ?? changAnCampus),
              onChanged: (value) => _run(
                context,
                () => repository.saveCalendarDisplay(
                  timetableTerm: term.id,
                  termReferenceTimetable: value,
                ),
              ),
            ),
          ],
        ),
        _BuiltInBells(repository: repository, term: term),
        _Group(
          title: '自定义作息及历史版本',
          action: TextButton(
            onPressed: () => editBells(context, repository, term),
            child: const Text('新增作息'),
          ),
          children: [
            if (profiles.isEmpty) const ListTile(title: Text('暂无自定义作息')),
            for (final profile in profiles)
              ExpansionTile(
                title: Text(snapshot.campusLabel(profile.data.campus)!),
                subtitle: Text(dateSpan(profile.data.dates)),
                children: [
                  for (final period in profile.data.periods.entries)
                    ListTile(
                      dense: true,
                      title: Text('第 ${period.key} 节'),
                      trailing: Text(lessonTimeLabel(period.value)),
                    ),
                  if (!term.data.dates.last.isBefore(civilDay(DateTime.now())))
                    TextButton(
                      onPressed: () =>
                          editBells(context, repository, term, copy: profile),
                      child: const Text('编辑后续作息'),
                    ),
                  if (profile.data.dates.first.isAfter(
                    civilDay(DateTime.now()),
                  ))
                    TextButton(
                      onPressed: () => _confirm(
                        context,
                        '删除此作息版本？',
                        () => repository.remove(profile),
                      ),
                      child: const Text('删除尚未生效的版本'),
                    ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _BuiltInBells extends StatelessWidget {
  const _BuiltInBells({required this.repository, this.term});

  final AcademicRepository repository;
  final AcademicRecord<AcademicTerm>? term;

  @override
  Widget build(BuildContext context) {
    final start = civilDay(DateTime.now());
    return _Group(
      title: '学校内置作息',
      children: [
        for (final (title, campus, summer) in const [
          ('长安校区', changAnCampus, false),
          ('友谊校区 · 冬季', friendshipCampus, false),
          ('友谊校区 · 夏季', friendshipCampus, true),
        ])
          _profile(context, title, campus, summer, start),
      ],
    );
  }

  Widget _profile(
    BuildContext context,
    String title,
    String campus,
    bool summer,
    DateTime today,
  ) {
    final periods = builtInCampusPeriods(campus, friendshipSummer: summer);
    final term = this.term;
    final canEdit = term != null && !term.data.dates.last.isBefore(today);
    return ExpansionTile(
      title: Text(title),
      subtitle: Text('${periods.length} 节'),
      children: [
        for (final period in periods.entries)
          ListTile(
            dense: true,
            title: Text('第 ${period.key} 节'),
            trailing: Text(lessonTimeLabel(period.value)),
          ),
        if (canEdit)
          Wrap(
            children: [
              TextButton(
                onPressed: () => editBells(
                  context,
                  repository,
                  term,
                  initialCampus: campus,
                  builtIn: periods,
                ),
                child: const Text('按此作息编辑'),
              ),
              TextButton(
                onPressed: () => _confirm(
                  context,
                  '后续恢复使用$title内置作息？',
                  () => repository.save(
                    CampusBells(
                      campus: campus,
                      dates: DayRange(
                        today.isBefore(term.data.dates.first)
                            ? term.data.dates.first
                            : today,
                        term.data.dates.last,
                      ),
                      periods: periods,
                    ),
                    termId: term.id,
                  ),
                ),
                child: const Text('后续使用内置时间'),
              ),
            ],
          ),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.title, required this.children, this.action});
  final String title;
  final List<Widget> children;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.symmetric(vertical: 5),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              ?action,
            ],
          ),
        ),
        ...children,
      ],
    ),
  );
}

Future<void> _run(BuildContext context, Future<void> Function() action) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
  } catch (error) {
    if (messenger.mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(error is FormatException ? error.message : '操作失败，请重试。'),
        ),
      );
    }
  }
}

Future<void> _confirm(
  BuildContext context,
  String title,
  Future<void> Function() action, {
  String? message,
}) async {
  final confirm = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('确认'),
        ),
      ],
    ),
  );
  if (confirm == true && context.mounted) await _run(context, action);
}

class _PersonalDatesPage extends ConsumerWidget {
  const _PersonalDatesPage({required this.date});
  final DateTime date;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = ref.read(academicRepositoryProvider);
    final snapshot = ref.watch(academicSnapshotProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('个人纪念日'),
        actions: [
          IconButton(
            tooltip: '新增纪念日',
            icon: const Icon(Icons.add),
            onPressed: () => editMark(context, repository, null, initial: date),
          ),
        ],
      ),
      body: snapshot.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) =>
            const StatePanel(kind: StateKind.error, title: '读取纪念日失败'),
        data: (data) {
          final marks =
              data
                  .of<CalendarMark>()
                  .where((mark) => mark.termId == null)
                  .toList()
                ..sort(
                  (a, b) => a.data.dates.first.compareTo(b.data.dates.first),
                );
          if (marks.isEmpty) {
            return const StatePanel(kind: StateKind.empty, title: '暂无个人纪念日');
          }
          return ListView(
            children: [
              for (final mark in marks)
                ListTile(
                  title: Text(mark.data.name),
                  subtitle: Text(
                    '${markKinds[mark.data.type]} · ${civilKey(mark.data.dates.first)}${mark.data.repeatsYearly ? ' · 每年' : ''}',
                  ),
                  onTap: () => editMark(context, repository, null, item: mark),
                  trailing: IconButton(
                    tooltip: '删除纪念日',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _confirm(
                      context,
                      '删除纪念日？',
                      () => repository.remove(mark),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
