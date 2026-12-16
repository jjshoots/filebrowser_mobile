import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/api/models.dart';
import 'package:filebrowser_mobile/src/ui/text_viewer_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/l10n.dart';
import 'support/mock_adapter.dart';

const _jwt = 'eyJhbGciOiJIUzI1NiJ9.'
    'eyJleHAiOjk5OTk5OTk5OTksInVzZXJuYW1lIjoidCJ9.'
    'sig';

FileBrowserClient _client(MockAdapter adapter) =>
    FileBrowserClient(baseUrl: 'https://s.example', adapter: adapter)
      ..adoptToken(_jwt)
      ..setSource('files');

FbResource _file(String name, int size) =>
    FbResource(path: '/$name', name: name, size: size, isDir: false);

Widget _wrap(Widget child) => l10nWrap(child);

void main() {
  testWidgets('abort a growing log even when the server ignores Range',
      (tester) async {
    var sent = 0;
    Stream<Uint8List> log() async* {
      for (var i = 0; i < 64; i++) {
        sent++;
        yield Uint8List(65536);
      }
    }

    final adapter = MockAdapter((_) => ResponseBody(log(), 200));
    await tester.pumpWidget(_wrap(TextViewerScreen(
      client: _client(adapter),
      resource: _file('growing.log', 0),
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('Too large to preview'), findsOneWidget);
    expect(sent, lessThan(24));
    expect(adapter.requests.single.headers['Range'], 'bytes=0-1048576');
    expect(adapter.requests.single.cancelToken?.isCancelled, isTrue);
  });

  testWidgets('show the complete text for a valid range response',
      (tester) async {
    final adapter =
        MockAdapter((_) => ResponseBody.fromString('hello', 206, headers: {
              'content-range': ['bytes 0-4/5']
            }));
    await tester.pumpWidget(_wrap(TextViewerScreen(
      client: _client(adapter),
      resource: _file('small.txt', 0),
    )));
    await tester.pumpAndSettle();
    expect(find.text('hello'), findsOneWidget);
  });

  testWidgets('never display a partial response as the whole file',
      (tester) async {
    final adapter =
        MockAdapter((_) => ResponseBody.fromString('hello', 206, headers: {
              'content-range': ['bytes 0-4/9200000']
            }));
    await tester.pumpWidget(_wrap(TextViewerScreen(
      client: _client(adapter),
      resource: _file('partial.txt', 4),
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('Too large to preview'), findsOneWidget);
    expect(find.text('hello'), findsNothing);
  });

  testWidgets('a range on an empty file still opens', (tester) async {
    final adapter =
        MockAdapter((_) => ResponseBody.fromString('', 416, headers: {
              'content-range': ['bytes */0']
            }));
    await tester.pumpWidget(_wrap(TextViewerScreen(
      client: _client(adapter),
      resource: _file('empty.txt', 0),
    )));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsNothing);
    expect(find.textContaining('Could not load'), findsNothing);
    expect(
        find.textContaining('empty file', findRichText: true), findsOneWidget);
  });

  testWidgets('renders fetched text and requests the right URL',
      (tester) async {
    final adapter = MockAdapter((_) => ResponseBody.fromString(
        'hello quantum\nline two', 200,
        headers: {
          Headers.contentTypeHeader: ['text/plain']
        }));
    await tester.pumpWidget(_wrap(TextViewerScreen(
      client: _client(adapter),
      resource: _file('notes.txt', 22),
    )));
    await tester.pumpAndSettle();

    expect(find.textContaining('hello quantum'), findsOneWidget);
    final req = adapter.requests.single;
    expect(req.uri.path, '/api/resources/download');
    expect(req.uri.queryParameters['file'], '/notes.txt');
    expect(req.uri.queryParameters['source'], 'files');
  });

  testWidgets('a file over the cap is not fetched; offers Open with…',
      (tester) async {
    final adapter = MockAdapter((_) => MockAdapter.json({}));
    final client = _client(adapter);
    final actions = await fakeItemActions(client);
    final resource = _file('huge.log', TextViewerScreen.maxPreviewBytes + 1);
    await tester.pumpWidget(_wrap(TextViewerScreen(
      client: client,
      resource: resource,
      actions: actions,
    )));
    await tester.pumpAndSettle();

    expect(adapter.requests, isEmpty); // never downloaded
    expect(find.textContaining('Too large to preview'), findsOneWidget);
    // The body CTA (not the app-bar menu) hands off to the shared flow.
    await tester.tap(find.widgetWithText(FilledButton, 'Open with…'));
    await tester.pumpAndSettle();
    expect(actions.openedWith.single.path, resource.path);
  });

  testWidgets('a fetch failure shows the copyable error view with retry',
      (tester) async {
    var calls = 0;
    final adapter = MockAdapter((_) {
      calls++;
      if (calls == 1) return MockAdapter.json({}, status: 500);
      return ResponseBody.fromString('recovered', 200, headers: {
        Headers.contentTypeHeader: ['text/plain']
      });
    });
    await tester.pumpWidget(_wrap(TextViewerScreen(
      client: _client(adapter),
      resource: _file('flaky.txt', 9),
    )));
    await tester.pumpAndSettle();

    expect(find.textContaining('Could not load flaky.txt'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.textContaining('recovered'), findsOneWidget);
  });

  testWidgets('invalid UTF-8 decodes leniently instead of crashing',
      (tester) async {
    final adapter = MockAdapter((_) => ResponseBody.fromBytes(
        [0x68, 0x69, 0xFF, 0xFE, 0x21], 200,
        headers: {
          Headers.contentTypeHeader: ['application/octet-stream']
        }));
    await tester.pumpWidget(_wrap(TextViewerScreen(
      client: _client(adapter),
      resource: _file('weird.txt', 5),
    )));
    await tester.pumpAndSettle();

    // 'hi' survives; the invalid bytes become U+FFFD.
    expect(find.textContaining('hi'), findsOneWidget);
    expect(find.textContaining(utf8.decode([0xEF, 0xBF, 0xBD])), findsOneWidget);
  });
}
