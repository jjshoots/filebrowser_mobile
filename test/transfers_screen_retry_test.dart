import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/data/local_tree.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_record.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/ui/transfers_screen.dart';

import 'support/l10n.dart';
import 'support/mock_adapter.dart';

class _FakeAuth extends AuthController {
  _FakeAuth(this._client, PreferencesStore prefs) : super(prefs: prefs);
  final FileBrowserClient _client;
  @override
  FileBrowserClient? get client => _client;
  @override
  Future<void> ensureFreshSession() async {}
}

/// One failed upload whose Retry throws (its source can no longer be read).
class _FailingRetry extends TransferService {
  static const record = ChunkedUploadRecord(
    id: 'r1',
    filename: 'a.jpg',
    status: TransferStatus.failed,
    progress: 0.4,
    expectedFileSize: 10,
  );

  @override
  List<TransferRecord> get current => const [record];

  /// Number of [retry] calls.
  int retries = 0;

  @override
  Future<String> retry(TransferRecord record,
      {required FileBrowserClient client}) {
    retries++;
    throw const LocalTreeException(
        'size: provider does not report a byte length');
  }
}

void main() {
  testWidgets('a Retry that throws shows "Could not retry"', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await PreferencesStore.create();
    final client = FileBrowserClient(
        baseUrl: 'https://demo.example.com',
        adapter: MockAdapter((_) => MockAdapter.json({})))
      ..adoptToken('tok');
    final transfers = _FailingRetry();
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<TransferService>.value(value: transfers),
        ChangeNotifierProvider<AuthController>.value(
            value: _FakeAuth(client, prefs)),
      ],
      child: l10nWrap(const TransfersScreen()),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(l10nEn.actionRetry));
    await tester.pumpAndSettle();

    expect(
        find.text(l10nEn.transfersRetryFailed(
            'size: provider does not report a byte length')),
        findsOneWidget);
    expect(transfers.retries, 1);
  });
}
