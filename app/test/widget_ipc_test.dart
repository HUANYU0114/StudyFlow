import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:studyflow/app/widget_runtime.dart';
import 'package:studyflow/data/local_database.dart';
import 'package:studyflow/data/local_repositories.dart';
import 'package:studyflow/data/widget_data.dart';
import 'package:studyflow/data/widget_ipc.dart';
import 'package:studyflow/domain/local_item.dart';

void main() {
  test(
    'production loopback, durable receipts, stale revisions and recovered outbox',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'studyflow-widget-test-',
      );
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      addTearDown(() => temp.delete(recursive: true));
      final repository = DriftLocalItemRepository(database);
      await repository.add(
        const LocalItem(
          id: 'fixture',
          kind: ItemKind.todo,
          title: '验收待办',
          source: ItemSource.manual,
          precision: TimePrecision.unknown,
          completeness: DataCompleteness.complete,
          updatedAtUtcMs: 1,
        ),
      );
      final service = WidgetIpc(temp, WidgetData(database));
      addTearDown(service.close);
      await service.start();
      final endpoint =
          jsonDecode(await File('${temp.path}/endpoint.json').readAsString())
              as Map;
      final port = endpoint['port'] as int;
      final token = endpoint['token'];
      final client = HttpClient()..findProxy = (_) => "DIRECT";
      addTearDown(() => client.close(force: true));

      Map<String, Object?> action(String suffix, int revision, bool desired) =>
          {
            'v': 1,
            'type': 'toggleTodo',
            'actionId': '11111111-11aa-1111-1111-1111111111$suffix',
            'itemId': 'fixture',
            'expectedRevision': revision,
            'desired': desired,
          };

      Future<({int code, String body})> post(
        Object? payload, {
        String? host,
      }) async {
        final request = await client.post('127.0.0.1', port, '/action');
        if (host != null) request.headers.set(HttpHeaders.hostHeader, host);
        request.headers.contentType = ContentType.json;
        final bytes = utf8.encode(jsonEncode(payload));
        request.contentLength = bytes.length;
        request.add(bytes);
        final reply = await request.close();
        return (
          code: reply.statusCode,
          body: await utf8.decoder.bind(reply).join(),
        );
      }

      final mark = action('11', 1, true);
      expect(
        (await post({...mark, 'token': token}, host: 'localhost:$port')).code,
        403,
      );
      expect((await post({...mark, 'token': 'test-value'})).code, 401);
      expect((await post({'token': token})).code, 400);
      expect((await post({'token': token, 'invalid': 'a' * 5000})).code, 413);
      expect(
        jsonDecode((await post({...mark, 'token': token})).body)['status'],
        'applied',
      );
      expect(
        jsonDecode((await post({...mark, 'token': token})).body)['status'],
        'duplicate',
      );
      expect(
        (await repository.listActive()).single.completions.containsKey(''),
        isTrue,
      );
      expect(
        (jsonDecode(
              await File('${temp.path}/feed.json').readAsString(),
            )['layout']['slots']
            as List),
        isEmpty,
      );
      expect(
        jsonDecode(
          (await post({...action('12', 1, false), 'token': token})).body,
        )['status'],
        'stale',
      );

      final processing = File('${temp.path}/outbox.processing.1000.0');
      final active = File('${temp.path}/outbox.ndjson');
      await processing.writeAsString(
        'invalid\n${jsonEncode(action('13', 2, false))}\n',
        flush: true,
      );
      await active.writeAsString(
        '${jsonEncode(action('14', 3, true))}\n',
        flush: true,
      );
      await service.refresh();
      expect(await processing.exists(), isFalse);
      expect((await repository.listActive()).single.revision, 4);
      expect(
        (await repository.listActive()).single.completions.containsKey(''),
        isTrue,
      );
      final replay = jsonDecode(
        await File('${temp.path}/outbox-receipts.json').readAsString(),
      );
      expect((replay['receipts'] as List).map((value) => value['status']), [
        'applied',
        'applied',
      ]);
    },
  );
  test(
    'real WPF rendering and C# client against production Dart IPC',
    () async {
      final runtime = Platform.environment['SF_WIDGET_DOTNET']!;
      final app = Platform.environment['SF_WIDGET_DLL']!;
      final tool = Platform.environment['SF_WIDGET_SELFTEST']!;
      final evidence = Platform.environment['SF_WIDGET_SCREENSHOTS']!;
      final temp = await Directory.systemTemp.createTemp(
        'studyflow-widget-cross-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final database = StudyFlowDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = DriftLocalItemRepository(database);
      final now = DateTime.now();
      final today = now.toIso8601String().split('T').first;
      for (final (index, kind) in [
        ItemKind.exam,
        ItemKind.schedule,
        ItemKind.todo,
      ].indexed) {
        for (var copy = 0; copy < 2; copy++) {
          final begin = now.add(Duration(minutes: 25 + index * 20 + copy * 25));
          final end = begin.add(const Duration(minutes: 45));
          await repository.add(
            LocalItem(
              id: 'fixture-${kind.name}-$copy',
              kind: kind,
              title: switch (kind) {
                ItemKind.exam => '信号与系统考试',
                ItemKind.schedule => '综合实验准备',
                ItemKind.todo => '提交实验记录',
              },
              source: ItemSource.manual,
              precision: TimePrecision.minute,
              civilDate: today,
              startsAtUtcMs: begin.millisecondsSinceEpoch,
              endsAtUtcMs: kind == ItemKind.todo
                  ? null
                  : end.millisecondsSinceEpoch,
              completeness: DataCompleteness.complete,
              updatedAtUtcMs: 1,
              location: kind == ItemKind.todo ? null : '教西C9-901',
            ),
          );
        }
      }
      final service = WidgetIpc(temp, WidgetData(database));
      addTearDown(service.close);
      await service.start();
      for (final expanded in [false, true]) {
        final result = await Process.run(
          runtime,
          [
            app,
            '--widget-dir',
            temp.path,
            '--allow-multiple',
            '--no-tray',
            '--capture',
            '$evidence/${expanded ? 'expanded' : 'collapsed'}',
            '--capture-delay',
            '1200',
            '--exit-after',
            '4500',
            '--no-animation',
            if (expanded) ...['--expand', '--pin'],
          ],
          environment: {'STUDYFLOW_WIDGET_DIR': temp.path},
        );
        expect(result.exitCode, 0, reason: 'WPF capture');
      }
      final result = await Process.run(
        runtime,
        [tool, '--production-smoke'],
        environment: {'STUDYFLOW_WIDGET_DIR': temp.path},
      );
      expect(result.exitCode, 0, reason: 'C# IPC result: ${result.stdout}');
      expect(
        result.stdout,
        contains('PRODUCTION_IPC_APPLIED_AND_DURABLE_REPLAY=PASS'),
      );
      expect(
        (await repository.listActive()).where(
          (row) => row.completions.isNotEmpty,
        ),
        hasLength(1),
      );
    },
    skip:
        !Platform.isWindows ||
        !Platform.environment.containsKey('SF_WIDGET_DOTNET'),
  );
  test(
    'installed Windows bundle starts, stops and restarts its drawer',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'studyflow-widget-release-',
      );
      final db = StudyFlowDatabase(NativeDatabase.memory());
      final runtime = WidgetRuntime(
        db,
        desktopExecutable: Platform.environment['SF_WIDGET_BUNDLE_EXE']!,
      );
      const storage = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.studyflow.LocalStorageHostApi.readSupportDirectory',
        StandardMessageCodec(),
      );
      final messenger =
          TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
      messenger.setMockDecodedMessageHandler(storage, (_) async => [temp.path]);
      final endpoint = File('${temp.path}/widget/endpoint.json');
      final log = File('${temp.path}/widget/drawer.log');
      Future<void> verifyDrawer(int expectedLaunches) async {
        for (var i = 0; i < 40; i++) {
          if (await log.exists() &&
              RegExp(
                    'StudyFlow 桌面抽屉启动',
                  ).allMatches(await log.readAsString()).length >=
                  expectedLaunches) {
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        fail('Packaged WPF process did not write its startup marker');
      }

      try {
        await runtime.configureDesktop(true, false);
        expect((await runtime.desktopSettings()).enabled, isTrue);
        expect(await endpoint.exists(), isTrue);
        await verifyDrawer(1);
        expect(runtime.desktopState.value.$1, isTrue);
        await runtime.restartDesktop();
        await verifyDrawer(2);
        expect(runtime.desktopState.value.$1, isTrue);
        await runtime.configureDesktop(false, false);
        expect((await runtime.desktopSettings()).enabled, isFalse);
        expect(await endpoint.exists(), isFalse);
        await runtime.configureDesktop(true, false);
        await verifyDrawer(3);
        expect(await endpoint.exists(), isTrue);
        await runtime.close();
        expect(await endpoint.exists(), isFalse);
        expect(runtime.desktopState.value.$1, isFalse);
        expect((await runtime.desktopSettings()).enabled, isTrue);
      } on DrawerConfigurationException catch (error) {
        fail(error.message);
      } finally {
        await runtime.configureDesktop(false, false);
        await runtime.close();
        await db.close();
        messenger.setMockDecodedMessageHandler(storage, null);
        await temp.delete(recursive: true);
      }
    },
    skip:
        !Platform.isWindows ||
        !Platform.environment.containsKey('SF_WIDGET_BUNDLE_EXE'),
  );
}
