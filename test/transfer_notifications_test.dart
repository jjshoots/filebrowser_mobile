import 'dart:async';

import 'package:background_downloader/background_downloader.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_notifications.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_record.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('net.ametsuyu.files/transfers');
const _second = Duration(seconds: 1);
const _idleGrace = Duration(milliseconds: 250);

ChunkedUploadRecord _upload(
  double progress, {
  TransferStatus status = TransferStatus.running,
  int size = 1000,
}) =>
    ChunkedUploadRecord(
      id: 'upload',
      filename: 'private-upload.bin',
      status: status,
      progress: progress,
      expectedFileSize: size,
    );

TaskTransferRecord _download(
  double progress, {
  TaskStatus status = TaskStatus.running,
  int size = 9000,
}) =>
    TaskTransferRecord(
      task: DownloadTask(
        taskId: 'download',
        filename: 'private-download.bin',
        url: 'https://example.test/file',
        headers: const {'Authorization': 'Bearer test-token'},
      ),
      taskStatus: status,
      progress: progress,
      expectedFileSize: size,
    );

Map<String, int> _summary(int uploads, int downloads, int percent,
        [int speed = 0]) =>
    {
      'uploads': uploads,
      'downloads': downloads,
      'percent': percent,
      'bytesPerSecond': speed
    };

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <MethodCall>[];

  TransferNotifications create(WidgetTester tester,
      {Future<void> Function()? onTimeout}) {
    final clock = tester.binding.clock;
    final started = clock.now();
    final notifications = TransferNotifications(
      onTimeout: onTimeout ?? () async {},
      elapsed: () => clock.now().difference(started),
    );
    addTearDown(notifications.dispose);
    return notifications;
  }

  Future<ByteData?> callDart(String method) {
    final reply = Completer<ByteData?>();
    unawaited(messenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(MethodCall(method)),
      reply.complete,
    ));
    return reply.future;
  }

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  testWidgets(
      'Starts immediately and counts queued, running, and retrying transfers',
      (tester) async {
    final notifications = create(tester);
    notifications.put(_upload(0.3, status: TransferStatus.enqueued));
    await tester.pump();
    expect(calls.single.method, 'update');
    expect(calls.single.arguments, _summary(1, 0, 30));

    notifications.put(_upload(0.3));
    notifications.put(_download(0, status: TaskStatus.waitingToRetry));
    await tester.pump(_second);
    expect(calls.last.arguments, _summary(1, 1, 3));

    notifications.put(_upload(0.3, status: TransferStatus.paused));
    await tester.pump(_second);
    expect(calls.last.arguments, _summary(0, 1, 0));

    notifications.put(_download(0, status: TaskStatus.paused));
    await tester.pump(_idleGrace);
    expect(calls.last.method, 'stop');
    expect(calls.last.arguments, isNull);
    notifications.dispose();
  });

  testWidgets('Keeps completed bytes in the weighted progress for the batch',
      (tester) async {
    final notifications = create(tester);
    notifications.put(_upload(0.9));
    notifications.put(_download(0.3));
    await tester.pump(_second);
    expect(calls.last.arguments, _summary(1, 1, 36));

    final complete = _upload(1, status: TransferStatus.complete, size: -1);
    notifications.put(complete);
    notifications.put(complete);
    await tester.pump(_second);
    expect(calls.last.arguments, _summary(0, 1, 37, 100));

    notifications.clear();
    notifications.put(_download(0.3));
    await tester.pump();
    expect(calls.last.arguments, _summary(0, 1, 30));
    notifications.dispose();
  });

  testWidgets('Sums speed across transfers and drops it when bytes stop moving',
      (tester) async {
    final notifications = create(tester);
    notifications.put(_upload(0.1, size: 4000));
    notifications.put(_download(0.8, size: -1));
    await tester.pump(_second);
    expect(calls.last.arguments, _summary(1, 1, -1));

    notifications.put(_upload(0.2, size: 4000));
    notifications.put(_download(0.8, size: 6000));
    await tester.pump(_second);
    expect(calls.last.arguments, _summary(1, 1, 56, 400));

    final previousCount = calls.length;
    notifications.put(_upload(0.3, size: 4000));
    notifications.put(_upload(0.35, size: 4000));
    notifications.put(_upload(0.45, size: 4000));
    notifications.put(_download(0.9, size: 6000));
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls, hasLength(previousCount));
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls, hasLength(previousCount + 1));
    expect(calls.last.arguments, _summary(1, 1, 72, 1000));

    await tester.pump(_second);
    expect(calls.last.arguments, _summary(1, 1, 72, 667));
    await tester.pump(const Duration(seconds: 6));
    expect(calls.last.arguments, _summary(1, 1, 72));
    final idleCount = calls.length;
    await tester.pump(_second);
    expect(calls, hasLength(idleCount));
    notifications.dispose();
  });

  testWidgets(
      'Drops speed during retries and measures fresh progress after a reset',
      (tester) async {
    final notifications = create(tester);
    notifications.put(_upload(0.7));
    notifications.put(_upload(0.9));
    notifications.put(_upload(0, status: TransferStatus.retrying));
    await tester.pump(_second);
    expect(calls.last.arguments, _summary(1, 0, 0));

    notifications.put(_upload(0.1));
    await tester.pump(_second);
    expect(calls.last.arguments, _summary(1, 0, 10, 100));
    notifications.dispose();
  });

  testWidgets('Reuses one notification across short consecutive transfers',
      (tester) async {
    final notifications = create(tester);
    notifications.put(_upload(0));
    notifications.put(_upload(1, status: TransferStatus.complete));
    await tester.pump(const Duration(milliseconds: 100));
    notifications.put(_download(0));
    notifications.put(_download(1, status: TaskStatus.complete));
    await tester.pump(const Duration(milliseconds: 249));
    expect(calls.single.method, 'update');

    await tester.pump(const Duration(milliseconds: 1));
    expect(calls.map((call) => call.method), ['update', 'stop']);
    notifications.dispose();
  });

  testWidgets('Forwards native timeout and removes the handler on disposal',
      (tester) async {
    final timedOut = Completer<void>();
    var timeoutCalls = 0;
    final notifications = create(tester, onTimeout: () {
      timeoutCalls++;
      return timedOut.future;
    });

    final response = callDart('timeout');
    await tester.pump();
    expect(timeoutCalls, 1);
    timedOut.complete();
    expect(_channel.codec.decodeEnvelope((await response)!), isNull);

    notifications.put(_upload(0));
    notifications.put(_upload(1, status: TransferStatus.complete));
    notifications.dispose();
    notifications.put(_upload(0));
    await tester.pump(_second);
    expect(calls.map((call) => call.method), ['update', 'stop']);
    expect(await callDart('timeout'), isNull);
    expect(timeoutCalls, 1);
  });

  testWidgets('Tolerates missing or unavailable native notification calls',
      (tester) async {
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      if (call.method == 'update') throw MissingPluginException();
      throw PlatformException(code: 'service_unavailable');
    });
    final notifications = create(tester);
    notifications.put(_upload(0));
    await tester.pump(_second);
    notifications.clear();
    await tester.pump(_second);
    expect(calls.map((call) => call.method), ['update', 'stop']);
    expect(tester.takeException(), isNull);
    notifications.dispose();
  });
}
