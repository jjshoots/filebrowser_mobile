import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../api/media_transport.dart';
import '../api/opencloud_pending.dart';
import 'transfer_record.dart';

/// Streams one OpenCloud file to disk with credentials held in memory.
final class OpenCloudDownloadTask {
  OpenCloudDownloadTask({
    required this.id,
    required this.url,
    required File target,
    required File partial,
    this.onSessionExpired,
    this.freshHeaders,
    this.onUpdate,
  })  : _target = target,
        _partial = partial;

  final String id;
  final Uri url;
  File _target;
  final File _partial;
  final void Function()? onSessionExpired;
  final Future<Map<String, String>> Function()? freshHeaders;
  final void Function(OpenCloudDownloadRecord)? onUpdate;

  static const _timeout = Duration(seconds: 30);
  static final _tailRange = RegExp(r'^bytes ([0-9]+)-([0-9]+)/([0-9]+)$');

  TransferStatus _status = TransferStatus.enqueued;
  TransferStatus? _stop;
  Future<File?>? _run;
  MediaClient? _client;
  Map<String, String> _headers = const {};
  String? _etag;
  int _received = 0;
  int _total = -1;
  double _lastProgress = 0;
  final _sinceUpdate = Stopwatch()..start();

  double get _progress => _total > 0 ? (_received / _total).clamp(0, 1) : 0;

  OpenCloudDownloadRecord get snapshot => OpenCloudDownloadRecord(
        id: id,
        filename: p.basename(_target.path),
        status: _status,
        progress: _status == TransferStatus.complete ? 1 : _progress,
        expectedFileSize: _total,
      );

  Future<File?>? start({Map<String, String>? headers}) {
    if (_run != null || _status == TransferStatus.complete) return null;
    if (headers != null) _headers = headers;
    final offset =
        _status == TransferStatus.paused && _etag != null && _received != _total
            ? _received
            : 0;
    if (offset == 0) {
      _received = 0;
      _total = -1;
      _etag = null;
    }
    _stop = null;
    _status = TransferStatus.running;
    return _run = Future.microtask(() => _download(offset));
  }

  Future<bool> pause() async {
    if (_client == null || _stop != null) return false;
    _stop = TransferStatus.paused;
    _client?.close();
    await _run;
    return _status == TransferStatus.paused;
  }

  Future<bool> cancel() async {
    if (!_status.isActive) return false;
    _stop = TransferStatus.canceled;
    _client?.close();
    await (_run ??= Future<File?>.microtask(() async {
      await _deletePartial();
      _finish(TransferStatus.canceled);
      return null;
    }));
    return true;
  }

  Future<File?> _download(int offset) async {
    File? result;
    if (_stop == null) {
      final client = _client = MediaClient(http.Client());
      try {
        final resume = offset > 0 && await _partial.exists();
        if (_stop == null) await _receive(client, resume ? offset : 0);
        // Publish the complete file atomically. Cancellation can take effect
        // until the last write closes.
        if (_stop == null) {
          result = _target = _publish();
          _total = _received;
        }
      } on Exception {
        // Report failure after closing the connection and removing the partial.
      } finally {
        client.close();
        _client = null;
      }
    }
    if (result == null && _stop != TransferStatus.paused) {
      await _deletePartial();
    }
    _finish(result == null
        ? _stop ?? TransferStatus.failed
        : TransferStatus.complete);
    return result;
  }

  // Reserve the final name before renaming. A second transfer can finish at
  // the same time or while Android moves this file into shared storage.
  File _publish() {
    final stem = p.withoutExtension(_target.path);
    final ext = p.extension(_target.path);
    for (var index = 1;; index++) {
      final target = index == 1 ? _target : File('$stem ($index)$ext');
      try {
        target.createSync(exclusive: true);
      } on PathExistsException {
        continue;
      }
      try {
        return _partial.renameSync(target.path);
      } on FileSystemException {
        target.deleteSync();
        rethrow;
      }
    }
  }

  Future<void> _receive(MediaClient client, int offset,
      [int attempt = 0]) async {
    if (freshHeaders != null) _headers = await freshHeaders!();
    if (_stop != null) return;
    final request = http.Request('GET', url)
      ..headers.addAll(_headers)
      ..headers[HttpHeaders.acceptEncodingHeader] = 'identity';
    if (offset > 0) {
      request.headers[HttpHeaders.rangeHeader] = 'bytes=$offset-';
      request.headers[HttpHeaders.ifRangeHeader] = _etag!;
    }
    final response = await client.send(request).timeout(_timeout);
    if (_stop != null) return;
    if (response.statusCode == 425 && attempt < pendingDelays.length) {
      await response.stream.drain<void>().timeout(_timeout);
      await Future<void>.delayed(pendingDelays[attempt]);
      if (_stop == null) await _receive(client, offset, attempt + 1);
      return;
    }
    if (response.statusCode == HttpStatus.unauthorized) {
      onSessionExpired?.call();
      throw const HttpException('Your OpenCloud session expired.');
    }
    final encoding = response.headers[HttpHeaders.contentEncodingHeader];
    if (encoding != null && encoding.toLowerCase() != 'identity') {
      throw const FormatException('Unexpected download encoding.');
    }
    final tag = response.headers[HttpHeaders.etagHeader];
    final append = response.statusCode == HttpStatus.partialContent;
    if (append) {
      final range = _tailRange
          .firstMatch(response.headers[HttpHeaders.contentRangeHeader] ?? '');
      final total = int.tryParse(range?[3] ?? '');
      final last = int.tryParse(range?[2] ?? '');
      if (offset == 0 ||
          int.tryParse(range?[1] ?? '') != offset ||
          total == null ||
          total <= offset ||
          last != total - 1 ||
          (_total >= 0 && _total != total) ||
          (tag != null && tag != _etag)) {
        throw const FormatException('Invalid download range.');
      }
      _total = total;
    } else if (response.statusCode == HttpStatus.ok) {
      _received = 0;
      _total = response.contentLength ?? -1;
      _etag =
          tag != null && tag.startsWith('"') && tag.endsWith('"') ? tag : null;
    } else {
      throw HttpException('Download failed (HTTP ${response.statusCode}).');
    }
    _emit();
    await _partial.parent.create(recursive: true);
    if (_stop != null) return;
    final output =
        await _partial.open(mode: append ? FileMode.append : FileMode.write);
    try {
      if (append && await output.length() != offset) {
        throw const FormatException('Incomplete local download.');
      }
      await for (final bytes in response.stream.timeout(_timeout)) {
        if (_stop != null) return;
        await output.writeFrom(bytes);
        _received += bytes.length;
        if (_progress - _lastProgress >= 0.01 ||
            _sinceUpdate.elapsedMilliseconds >= 400) {
          _emit();
        }
      }
    } finally {
      await output.close();
    }
    if (_total >= 0 && _total != _received) {
      throw const FormatException('Incomplete download.');
    }
  }

  Future<void> _deletePartial() async {
    try {
      await _partial.delete();
    } on FileSystemException {
      // A canceled or failed download may never have opened the file.
    }
  }

  void _finish(TransferStatus status) {
    if (status != TransferStatus.paused) _headers = const {};
    _run = null;
    _status = status;
    _emit();
  }

  void _emit() {
    _sinceUpdate.reset();
    _lastProgress = _progress;
    onUpdate?.call(snapshot);
  }
}
