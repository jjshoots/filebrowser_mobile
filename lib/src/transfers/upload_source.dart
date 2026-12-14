/// Where the bytes of an upload come from. A file picked through
/// `file_picker` is a readable path in the app cache; a file found by walking
/// a picked device folder is only readable through its content URI.
sealed class UploadSource {
  const UploadSource();
}

/// A file the app can open with `dart:io`.
final class PathUploadSource extends UploadSource {
  const PathUploadSource(this.path);

  final String path;
}

/// A file readable only through its `content://` URI (Storage Access
/// Framework); the read grant comes with the picked folder.
final class UriUploadSource extends UploadSource {
  const UriUploadSource({
    required this.uri,
    required this.name,
    required this.size,
  });

  final Uri uri;

  /// File name sent to the server; a content URI does not contain one.
  final String name;

  /// Size the provider states, or null when it states none (see
  /// `TransferService.upload` for why null routes to the chunked engine).
  final int? size;
}
