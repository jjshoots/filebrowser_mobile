import 'package:filebrowser_mobile/src/ui/browser_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/l10n.dart';

void main() {
  group('folderUploadMessage', () {
    test('all files enqueued: the existing uploading text', () {
      expect(folderUploadMessage(l10nEn, 'Pics', 3, 0),
          l10nEn.browserUploadingCountFrom(3, 'Pics'));
    });

    test('some files unreadable: the uploading text, then the count', () {
      expect(folderUploadMessage(l10nEn, 'Pics', 3, 2),
          '${l10nEn.browserUploadingCountFrom(3, 'Pics')}, '
          '2 files could not be read');
    });

    test('no file readable: the folder-upload failure text', () {
      expect(folderUploadMessage(l10nEn, 'Pics', 0, 1),
          'Folder upload failed: 1 file could not be read');
    });
  });
}
