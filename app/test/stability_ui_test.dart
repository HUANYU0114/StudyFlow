import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/education_update_runtime.dart';
import 'package:studyflow/app/providers.dart';
import 'package:studyflow/data/education_update_state.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/integrations/education_boundary.dart';
import 'package:studyflow/ui/pages/ai_import_page.dart';
import 'package:studyflow/ui/pages/education_settings_page.dart';

class _Denied extends EducationUpdateRuntime {
  _Denied(super.database) : super(changed: () {});
  @override
  Future<List<String>> run(
    DateTime now, {
    bool immediate = false,
    bool startup = false,
    bool resume = false,
  }) async {
    final repo = EducationUpdateRepository(database, android: true);
    await repo.beginAutomatic(now, immediate: true);
    await repo.observed(
      const EducationPageResult('restricted', stage: '单点登录'),
      now,
    );
    const trace = ['学校页面限制了访问'];
    await repo.finishAttempt(now, now, false, trace);
    return trace;
  }
}

void main() {
  testWidgets(
    'manual failure then login and background success refresh in place',
    (tester) async {
      final db = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = EducationUpdateRepository(db, android: true);
      await repo.configure(true, 1);
      await repo.authenticated(now: DateTime.now());
      final scope = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          educationUpdateRuntimeProvider.overrideWithValue(_Denied(db)),
        ],
      );
      addTearDown(scope.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: const MaterialApp(home: EducationSettingsPage.automatic()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('立即更新'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('立即更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('立即更新'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, 1500));
      await tester.pumpAndSettle();
      expect(find.text('上次更新遇到问题'), findsOneWidget);
      final later = DateTime.now().add(const Duration(hours: 4));
      await repo.authenticated(now: later, verifiedOfficialLogin: true);
      scope.read(educationUpdateRevisionProvider.notifier).state++;
      await tester.pumpAndSettle();
      expect(find.textContaining('限制了访问'), findsNothing);
      expect(find.text('最近一次更新成功'), findsNothing);
      expect(await repo.lastRun(), contains('学校页面限制了访问'));
      await repo.imported(later);
      scope.read(educationUpdateRevisionProvider.notifier).state++;
      await tester.pumpAndSettle();
      expect(find.text('最近一次更新成功'), findsOneWidget);
      expect(find.textContaining('限制了访问'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('manual candidate opens calendar and time dialogs', (
    tester,
  ) async {
    final db = StudyFlowDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: AiImportPage()),
      ),
    );
    await tester.pumpAndSettle();
    final menu = find.text('手动录入／排程').first;
    await tester.ensureVisible(menu);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('日程').last);
    await tester.pumpAndSettle();
    for (final key in ['选择日期', '选择时刻']) {
      final picker = find.byTooltip(key).first;
      await tester.ensureVisible(picker);
      await tester.pumpAndSettle();
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(
        find.byType(key == '选择日期' ? DatePickerDialog : TimePickerDialog),
        findsOneWidget,
      );
      await tester.tap(find.text('OK').last);
      await tester.pumpAndSettle();
    }
    expect(find.text('YYYY-MM-DD'), findsNothing);
  });
}
