import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/services.dart';

import '../api/models.dart';

/// A device folder the user picked, kept as its Storage Access Framework tree
/// URI. The URI carries the read grant; a plain path derived from it does not,
/// which is why a `dart:io` walk of a picked folder sees no media files under
/// scoped storage.
class LocalTreeRoot {
  const LocalTreeRoot({required this.uri, required this.name});

  /// The `content://` tree URI returned by the folder picker.
  final Uri uri;

  /// The folder's display name as Android shows it. Never derived from [uri],
  /// whose last segment is a document id such as `primary:DCIM/Camera`.
  final String name;
}

/// One file below a [LocalTreeRoot].
class LocalTreeFile {
  const LocalTreeFile({
    required this.uri,
    required this.relativePath,
    required this.size,
  });

  /// A document URI built under the tree, so the tree's grant covers it.
  final Uri uri;

  /// Path below the root: `/` separators, no leading `/`, no `..` segment.
  final String relativePath;

  /// The size the provider states, or null when it states none or a negative
  /// one. A routing hint only: the upload measures the length when it starts.
  final int? size;
}

/// Any failure of a [LocalTree] operation. A denied or broken read must reach
/// the user as an error, never as an empty folder.
class LocalTreeException implements Exception {
  const LocalTreeException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Reads a device folder picked through the Storage Access Framework, so no
/// storage permission is needed.
abstract interface class LocalTree {
  /// Lets the user pick a folder and takes a persisted read grant on it, so
  /// background uploads keep working after the activity is destroyed.
  /// Returns null when the user cancels.
  Future<LocalTreeRoot?> pick();

  /// Every file below [root] at any depth, each exactly once. Hidden entries
  /// (name starts with `.`) and virtual documents are skipped.
  Future<List<LocalTreeFile>> list(Uri root);

  /// The current byte length of [file], or throws.
  Future<int> size(Uri file);

  /// Returns the provider's modification time, if available.
  Future<int?> modified(Uri file);

  /// Exactly [length] bytes of [file] starting at [offset], or throws.
  Future<Uint8List> read(Uri file, {required int offset, required int length});

  /// Drops every persisted grant this app took [before] the given time.
  /// Grants are capped per app; the transfer service calls this only when no
  /// upload can need one (a cold start with an empty upload queue, and
  /// sign-out). The cutoff spares a folder picked while that check ran.
  Future<void> releaseGrants({required DateTime before});
}

/// The production [LocalTree]: the picker comes from `background_downloader`,
/// everything else from the app's own `LocalTreeChannel` (Kotlin).
class ChannelLocalTree implements LocalTree {
  ChannelLocalTree({
    MethodChannel channel = const MethodChannel(channelName),
    Future<Uri?> Function()? pickDirectory,
  })  : _channel = channel,
        _pickDirectory = pickDirectory ?? _pluginPickDirectory;

  /// Must match `LocalTreeChannel.CHANNEL` on the Kotlin side.
  static const channelName = 'filebrowser_mobile/local_tree';

  final MethodChannel _channel;
  final Future<Uri?> Function() _pickDirectory;

  static Future<Uri?> _pluginPickDirectory() =>
      FileDownloader().uri.pickDirectory(persistedUriPermission: true);

  @override
  Future<LocalTreeRoot?> pick() => _guard('pick', () async {
        final uri = await _pickDirectory();
        if (uri == null) return null;
        final name = await _channel
            .invokeMethod<String>('name', {'treeUri': uri.toString()});
        if (name == null || !isSafeFileName(name)) {
          throw const LocalTreeException(
              'The provider returned an invalid folder name.');
        }
        return LocalTreeRoot(uri: uri, name: name);
      });

  @override
  Future<List<LocalTreeFile>> list(Uri root) => _guard('list', () async {
        final raw = await _channel
            .invokeListMethod<Object?>('list', {'treeUri': root.toString()});
        if (raw == null) throw const LocalTreeException('list: no reply');
        return [for (final entry in raw) _decodeFile(entry)];
      });

  @override
  Future<int> size(Uri file) => _guard('size', () async {
        final size =
            await _channel.invokeMethod<int>('size', {'uri': file.toString()});
        if (size == null || size < 0) {
          throw const LocalTreeException('size: the provider states no size');
        }
        return size;
      });

  @override
  Future<int?> modified(Uri file) => _guard('modified',
      () => _channel.invokeMethod<int>('modified', {'uri': file.toString()}));

  @override
  Future<Uint8List> read(Uri file,
          {required int offset, required int length}) =>
      _guard('read', () async {
        final bytes = await _channel.invokeMethod<Uint8List>('read', {
          'uri': file.toString(),
          'offset': offset,
          'length': length,
        });
        if (bytes == null || bytes.length != length) {
          throw LocalTreeException(
              'read: expected $length bytes, got ${bytes?.length ?? 0}');
        }
        return bytes;
      });

  @override
  Future<void> releaseGrants({required DateTime before}) => _guard(
      'releaseGrants',
      () => _channel.invokeMethod<void>(
          'releaseGrants', {'beforeMillis': before.millisecondsSinceEpoch}));

  /// Maps every platform failure to [LocalTreeException], so callers handle
  /// one type and no failure can pass as an empty result.
  static Future<T> _guard<T>(String method, Future<T> Function() body) async {
    try {
      return await body();
    } on PlatformException catch (e) {
      throw LocalTreeException('$method: ${e.message ?? e.code}');
    } on MissingPluginException catch (e) {
      throw LocalTreeException('$method: ${e.message ?? 'no platform code'}');
    }
  }

  /// Decodes one `{uri, relativePath, size}` map from the channel, and checks
  /// the path promise of [LocalTreeFile.relativePath] so a remote path built
  /// from it cannot escape the destination folder.
  static LocalTreeFile _decodeFile(Object? entry) {
    if (entry is! Map) {
      throw const LocalTreeException('list: malformed entry');
    }
    final uri = entry['uri'];
    final relativePath = entry['relativePath'];
    final size = entry['size'];
    if (uri is! String || relativePath is! String || size is! int?) {
      throw const LocalTreeException('list: malformed entry');
    }
    final segments = relativePath.split('/');
    if (relativePath.isEmpty ||
        relativePath.startsWith('/') ||
        segments.any((s) => !isSafeFileName(s))) {
      throw const LocalTreeException(
          'The provider returned an invalid file path.');
    }
    return LocalTreeFile(
      uri: Uri.parse(uri),
      relativePath: relativePath,
      size: size != null && size < 0 ? null : size,
    );
  }
}
