import 'package:filebrowser_mobile/src/data/local_tree.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel(ChannelLocalTree.channelName);
final _tree = Uri.parse('content://com.android.externalstorage.documents/tree/primary%3APics');
final _doc = Uri.parse('content://com.android.externalstorage.documents/tree/primary%3APics/document/primary%3APics%2Fa.jpg');

/// Answers every channel call with [handler], recording the calls.
List<MethodCall> _mockChannel(Object? Function(MethodCall call) handler) {
  final calls = <MethodCall>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async {
    calls.add(call);
    return handler(call);
  });
  addTearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, null));
  return calls;
}

Never _denied(MethodCall _) =>
    throw PlatformException(code: 'local_tree', message: 'permission denied');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ChannelLocalTree', () {
    test('rejects an unsafe provider folder name before any upload', () async {
      for (final name in ['..', '.', '/root', 'a/b', r'a\b', 'bad\nname']) {
        _mockChannel((_) => name);
        final tree = ChannelLocalTree(pickDirectory: () async => _tree);
        await expectLater(tree.pick(), throwsA(isA<LocalTreeException>()));
      }
    });
    test('pick asks the channel for the display name of the picked tree',
        () async {
      final calls = _mockChannel((_) => 'Pics');
      final tree = ChannelLocalTree(pickDirectory: () async => _tree);

      final root = await tree.pick();

      expect(root?.uri, _tree);
      expect(root?.name, 'Pics');
      expect(calls.single.method, 'name');
      expect(calls.single.arguments, {'treeUri': _tree.toString()});
    });

    test('pick returns null on cancel without calling the channel', () async {
      final calls = _mockChannel((_) => 'unused');
      final tree = ChannelLocalTree(pickDirectory: () async => null);

      expect(await tree.pick(), isNull);
      expect(calls, isEmpty);
    });

    test('list decodes entries, including a null or negative size', () async {
      _mockChannel((_) => [
            {'uri': _doc.toString(), 'relativePath': 'a.jpg', 'size': 1234},
            {
              'uri': '$_doc-2',
              'relativePath': 'sub/b.mp4',
              'size': null,
            },
            {'uri': '$_doc-3', 'relativePath': 'c.jpg', 'size': -1},
          ]);

      final files = await ChannelLocalTree().list(_tree);

      expect(files, hasLength(3));
      expect(files[0].uri, _doc);
      expect(files[0].relativePath, 'a.jpg');
      expect(files[0].size, 1234);
      expect(files[1].relativePath, 'sub/b.mp4');
      expect(files[1].size, isNull);
      expect(files[2].size, isNull, reason: 'a negative size is no size');
    });

    test('list rejects a relative path that could leave the root', () async {
      for (final bad in ['../x.jpg', '/x.jpg', 'a//b.jpg', '']) {
        _mockChannel((_) => [
              {'uri': _doc.toString(), 'relativePath': bad, 'size': 1},
            ]);
        await expectLater(ChannelLocalTree().list(_tree),
            throwsA(isA<LocalTreeException>()),
            reason: bad);
      }
    });

    test('size and read pass their arguments and return the reply', () async {
      final calls = _mockChannel((call) => switch (call.method) {
            'size' => 3,
            'read' => Uint8List.fromList([7, 8]),
            _ => null,
          });
      final tree = ChannelLocalTree();

      expect(await tree.size(_doc), 3);
      expect(await tree.read(_doc, offset: 1, length: 2), [7, 8]);
      expect(calls[1].arguments,
          {'uri': _doc.toString(), 'offset': 1, 'length': 2});
    });

    test('releaseGrants passes the cutoff as epoch milliseconds', () async {
      final calls = _mockChannel((_) => null);
      final before = DateTime.fromMillisecondsSinceEpoch(1765700000000);

      await ChannelLocalTree().releaseGrants(before: before);

      expect(calls.single.method, 'releaseGrants');
      expect(calls.single.arguments, {'beforeMillis': 1765700000000});
    });

    test('a read of the wrong length throws', () async {
      _mockChannel((_) => Uint8List.fromList([1]));

      await expectLater(ChannelLocalTree().read(_doc, offset: 0, length: 2),
          throwsA(isA<LocalTreeException>()));
    });

    group('maps PlatformException to LocalTreeException', () {
      test('pick (picker fails)', () async {
        final tree = ChannelLocalTree(pickDirectory: () async => _denied(
            const MethodCall('pickDirectory')));
        await expectLater(tree.pick(), throwsA(isA<LocalTreeException>()));
      });

      test('pick (name fails)', () async {
        _mockChannel(_denied);
        final tree = ChannelLocalTree(pickDirectory: () async => _tree);
        await expectLater(tree.pick(), throwsA(isA<LocalTreeException>()));
      });

      test('list', () async {
        _mockChannel(_denied);
        await expectLater(ChannelLocalTree().list(_tree),
            throwsA(isA<LocalTreeException>()));
      });

      test('size', () async {
        _mockChannel(_denied);
        await expectLater(ChannelLocalTree().size(_doc),
            throwsA(isA<LocalTreeException>()));
      });

      test('read', () async {
        _mockChannel(_denied);
        await expectLater(ChannelLocalTree().read(_doc, offset: 0, length: 1),
            throwsA(isA<LocalTreeException>()));
      });

      test('releaseGrants', () async {
        _mockChannel(_denied);
        await expectLater(
            ChannelLocalTree().releaseGrants(before: DateTime.now()),
            throwsA(isA<LocalTreeException>()));
      });

      test('a channel with no handler (MissingPluginException)', () async {
        // No mock handler is registered for the channel in this test.
        await expectLater(ChannelLocalTree().list(_tree),
            throwsA(isA<LocalTreeException>()));
      });

      test('the message names the method and keeps the platform text',
          () async {
        _mockChannel(_denied);
        await expectLater(
            ChannelLocalTree().list(_tree),
            throwsA(isA<LocalTreeException>().having(
                (e) => e.message, 'message', 'list: permission denied')));
      });
    });
  });
}
