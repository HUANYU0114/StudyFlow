import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/app/widget_runtime.dart';
import 'package:studyflow/data/widget_ipc.dart';
import 'package:studyflow/domain/daily_quotes.dart';
import 'package:studyflow/domain/widget_projection.dart';

import 'fixtures/widget_projection_fixture.dart';

void main() {
  test('Android identifies lessons independently of day-navigation keys', () {
    final snapshot = WidgetProjection.buildFeed(
      items: defaultItems(),
      academic: defaultAcademic(),
      now: baseNow,
    );
    final windows = jsonEncode(widgetEnvelope(snapshot));
    final android = mobileWidgetEnvelope(snapshot, baseNow);
    final feed = android['feed']! as Map;
    final rows = (feed['schedules']! as List).cast<Map>();
    expect(rows.every((slot) => slot['instanceId'] != null), isTrue);
    expect(rows.any((slot) => slot['isCourse'] == true), isTrue);
    expect(rows.any((slot) => slot['isCourse'] == false), isTrue);
    expect(jsonEncode(widgetEnvelope(snapshot)), windows);
    expect(windows, isNot(contains('isCourse')));
    expect(windows, isNot(contains('statements')));
    expect(android['statements'], widgetStatements(baseNow, empty: false));
  });

  test('Only an empty feed reuses the home empty-agenda statement', () {
    final snapshot = WidgetProjection.buildFeed(items: [], now: baseNow);
    final android = mobileWidgetEnvelope(snapshot, baseNow);
    final messages = (android['statements']! as List).cast<String>();
    expect(messages.first, todayStatement(baseNow, TodayQuoteKind.agenda).$1);
    expect(
      messages.first,
      isNot(
        widgetStatements(
          baseNow.add(const Duration(days: 1)),
          empty: true,
        ).first,
      ),
    );
    expect(
      messages.toSet().intersection(
        widgetStatements(baseNow, empty: false).toSet(),
      ),
      isEmpty,
    );
  });
}
