import 'package:flutter/material.dart';
import 'package:studyflow/domain/business_notice.dart';
import 'package:studyflow/data/notice_repository.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'shell_test.dart' show start, control;

void main() {
  testWidgets(
    'a phone can filter by a category beyond the first row and clear an empty filter',
    (t) async {
      await start(
        t,
        const Size(360, 740),
        seed: (db) async {
          final now = DateTime.now();
          await NoticeRepository(db).merge([
            BusinessNotice.event(
              kind: NoticeKind.exam,
              type: 'exam',
              identity: '1',
              change: 1,
              title: '考试地点更新',
              now: now,
            ),
          ], now);
        },
      );
      await t.tap(find.byTooltip('通知中心'));
      await t.pumpAndSettle();
      expect(find.text('考试地点更新'), findsOneWidget);
      await t.tap(find.text('全部类型'));
      await t.pumpAndSettle();
      await t.tap(find.text('同步').last);
      await t.pumpAndSettle();
      expect(find.text('考试地点更新'), findsNothing);
      await t.tap(find.text('查看全部通知'));
      await t.pumpAndSettle();
      expect(find.text('考试地点更新'), findsOneWidget);
      await t.tap(find.text('全部已读'));
      await t.pumpAndSettle();
      await t.tap(find.text('只看未读'));
      await t.pumpAndSettle();
      expect(find.text('没有未读通知'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'search reaches a child directly and preserves its context on back',
    (t) async {
      await start(t, const Size(390, 844));
      await t.tap(control('nav-settings'));
      await t.pumpAndSettle();
      final field = control('settings-search');
      await t.enterText(field, '教务自动更新');
      await t.pumpAndSettle();
      await t.tap(control('settings-automatic'));
      await t.pumpAndSettle();
      expect(find.text('周期自动更新'), findsOneWidget);
      await t.tap(find.text('周期自动更新'));
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await t.tap(find.text('继续编辑'));
      await t.pumpAndSettle();
      expect(
        t
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, '周期自动更新'),
            )
            .value,
        isTrue,
      );
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await t.tap(find.text('放弃修改'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(field).controller!.text, '教务自动更新');
      expect(t.widget<TextField>(field).focusNode!.hasFocus, isFalse);
      await t.tap(find.byTooltip('清除搜索'));
      await t.pumpAndSettle();
      expect(control('settings-backup'), findsOneWidget);
      expect(control('settings-local-grades'), findsOneWidget);
      await t.enterText(field, '作息');
      await t.pumpAndSettle();
      await t.tap(control('settings-planner-bells'));
      await t.pumpAndSettle();
      expect(find.text('校区与作息'), findsWidgets);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Windows keyboard opens search and Escape clears the filter',
    (t) async {
      await start(t, const Size(1200, 840));
      await t.tap(control('nav-settings'));
      await t.pumpAndSettle();
      final field = control('settings-search');
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      await t.enterText(field, '深色');
      await t.pumpAndSettle();
      expect(control('settings-appearance'), findsOneWidget);
      expect(control('settings-calendar'), findsNothing);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(control('settings-calendar'), findsOneWidget);
      await t.tap(control('settings-appearance'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(SwitchListTile, '界面动画'));
      await t.pumpAndSettle();
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(find.text('修改还没保存'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
