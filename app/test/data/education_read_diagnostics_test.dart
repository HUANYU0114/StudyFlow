import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyflow/integrations/education_boundary.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.studyflow.mobile/education');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test(
    'malformed reader output is a parse failure after navigation succeeds',
    () async {
      var evaluations = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'loadEducation':
            return 'loaded';
          case 'evalEducation':
            evaluations++;
            return 'invalid synthetic response';
          case 'closeEducation':
            return null;
          default:
            fail('Unexpected call: ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final result = (await EducationBoundary().readTerms(
        cancelled: () => false,
      )).result;
      expect(result.status, 'parse_error');
      expect(result.message, '官方数据结构无法解析');
      expect(
        result.transportFailure || result.restricted || result.needsLogin,
        isFalse,
      );
      expect(evaluations, 2);
    },
  );

  test(
    'maps Windows navigation evidence without retrying restricted reads',
    () async {
      final cases = [
        (status: 'restricted', reason: 'http', code: 412, expected: 'HTTP 412'),
        (status: 'restricted', reason: 'page', code: 0, expected: '页面提示'),
        (status: 'http_error', reason: 'http', code: 503, expected: 'HTTP 503'),
        (
          status: 'navigation_error',
          reason: 'webview',
          code: 7,
          expected: 'WebView2 状态 7',
        ),
        (
          status: 'unauthenticated',
          reason: 'http',
          code: 401,
          expected: '学校门户需要重新认证',
        ),
      ];
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      for (final sample in cases) {
        var navigations = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'closeEducation') return null;
          expect(call.method, 'loadEducation');
          expect((call.arguments as Map)['reusePortal'], true);
          navigations++;
          return {
            'status': sample.status,
            'reason': sample.reason,
            'phase': 'sso',
            'code': sample.code,
            'unused': 'synthetic-private-data',
          };
        });
        final result = (await EducationBoundary().readTerms(
          cancelled: () => false,
        )).result;
        expect(result.message, contains(sample.expected));
        expect(result.body, isNot(contains('unused')));
        expect(result.restricted, sample.status == 'restricted');
        expect(result.networkFailure, sample.status == 'navigation_error');
        expect(result.needsLogin, sample.status == 'unauthenticated');
        expect(navigations, 1);
      }
    },
  );
}
