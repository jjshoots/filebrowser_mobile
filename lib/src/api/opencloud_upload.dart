import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import 'models.dart';
import 'opencloud_pending.dart';
import 'upload_body.dart';

class OpenCloudUpload {
  OpenCloudUpload(this._dio, this._davUri, this._authHeaders);

  static const _tusHeaders = {'Tus-Resumable': '1.0.0'};
  static final _tusPath = RegExp(r'^/data/tus/[\w.~+=-]+/[\w.~+=-]+$');
  static final _stageName = RegExp(
    r'^\.ametsuyu-[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );
  // OpenCloud can accept concurrent MOVE requests despite Overwrite: F.
  static final _publications = <Uri, Future<void>>{};

  static Future<void> publish(Uri target, Future<void> Function() operation) =>
      _serial(_publications, target, operation);

  final Dio _dio;
  final Uri Function(String path) _davUri;
  final Map<String, String> Function() _authHeaders;
  final _uploads = <(Uri, String?), _TusUpload>{};
  final _active = <(Uri, String?), Future<void>>{};
  final _watchers = <(Uri, String?), Future<void> Function()>{};

  /// Returns upload recovery data once OpenCloud provides a signed URL.
  /// Store this data in encrypted storage.
  Map<String, String>? checkpoint(String path, {required String session}) {
    final target = _target(path);
    final upload = _uploads[(target, session)];
    final location = upload?.location;
    if (upload == null || location == null) return null;
    return {
      'target': target.toString(),
      'session': session,
      'totalSize': upload.totalSize.toString(),
      'override': upload.overwrite.toString(),
      'stage': upload.file.pathSegments.last,
      'location': location.toString(),
    };
  }

  /// Registers a checkpoint for validation against the next server offset.
  void restore(
    String path, {
    required String session,
    required int offset,
    required int totalSize,
    required bool override,
    required Map<String, String> checkpoint,
  }) {
    final target = _target(path);
    final stage = checkpoint['stage'];
    if (totalSize <= 0 ||
        offset < 0 ||
        offset > totalSize ||
        checkpoint['target'] != target.toString() ||
        checkpoint['session'] != session ||
        checkpoint['totalSize'] != totalSize.toString() ||
        checkpoint['override'] != override.toString() ||
        stage == null ||
        !isSafeFileName(stage) ||
        (override
            ? stage != target.pathSegments.last
            : !_stageName.hasMatch(stage) ||
                stage == target.pathSegments.last)) {
      throw const FormatException(
        'The OpenCloud upload checkpoint is invalid.',
      );
    }
    final location = _uploadLocation(target, checkpoint['location']);
    if (location.toString() != checkpoint['location']) {
      throw const FormatException(
        'The OpenCloud upload checkpoint is invalid.',
      );
    }

    final key = (target, session);
    final existing = _uploads[key];
    if (_active.containsKey(key) ||
        (existing != null &&
            (existing.location != location ||
                existing.file.pathSegments.last != stage ||
                existing.totalSize != totalSize ||
                existing.overwrite != override))) {
      throw StateError('This OpenCloud upload session is already in use.');
    }
    _uploads[key] = _TusUpload(target, totalSize, override, stage: stage)
      ..location = location
      ..offset = existing == null || offset > existing.offset
          ? offset
          : existing.offset
      ..committedOffset = offset
      ..reconcile = true
      ..restored = true;
  }

  /// Registers [onCreated] to run after the POST and before the first PATCH.
  void watch(
    String path, {
    required String session,
    required Future<void> Function() onCreated,
  }) {
    _watchers[(_target(path), session)] = onCreated;
  }

  void unwatch(String path, {required String session}) {
    _watchers.remove((_target(path), session));
  }

  Future<void> uploadChunk(
    String path, {
    required int offset,
    required int totalSize,
    required Uint8List bytes,
    String? session,
    bool override = false,
    void Function(int sent, int total)? onSendProgress,
    CancelToken? cancelToken,
  }) async {
    if (offset < 0 ||
        offset > totalSize ||
        bytes.length > totalSize - offset ||
        (bytes.isEmpty && offset != totalSize)) {
      throw ArgumentError('Enter a chunk within the declared upload size.');
    }
    final target = _target(path);
    final key = (target, session);
    await _serial(_active, key, () async {
      _checkCanceled(cancelToken);
      final existing = _uploads[key];
      final resumeAtZero = existing != null &&
          (existing.restored ||
              (existing.reconcile &&
                  existing.committedOffset == 0 &&
                  existing.totalSize == totalSize &&
                  existing.overwrite == override));
      if (offset == 0 && !resumeAtZero) {
        final old = _uploads.remove(key);
        if (old != null) await _discard(old);
        _uploads[key] = _TusUpload(target, totalSize, override);
      }
      final upload = _uploads[key];
      if (upload == null ||
          upload.totalSize != totalSize ||
          upload.overwrite != override) {
        throw _uploadError(
          'OpenCloud cannot continue the upload at this offset.',
        );
      }

      final isFinalChunk = offset + bytes.length == totalSize;
      try {
        Future<void> send() async {
          _checkCanceled(cancelToken);
          if (upload.location == null) {
            await _create(upload, cancelToken);
            final onCreated = _watchers[key];
            if (upload.location != null && onCreated != null) {
              try {
                await onCreated();
              } catch (_) {
                throw StateError('OpenCloud could not save upload recovery.');
              }
            }
            _checkCanceled(cancelToken);
          }
          await _patch(upload, offset, bytes, onSendProgress, cancelToken);
          if (isFinalChunk && !override) {
            await _request(
              'MOVE',
              upload.file,
              success: const {201, 204},
              headers: {'Destination': '$target', 'Overwrite': 'F'},
              cancelToken: cancelToken,
            );
          }
        }

        if (isFinalChunk) {
          await publish(target, send);
          _uploads.remove(key);
        } else {
          await send();
          upload.committedOffset = offset + bytes.length;
          upload.restored = false;
        }
      } catch (error) {
        if (error is DioException &&
            error.type == DioExceptionType.cancel &&
            upload.reconcile &&
            upload.location != null) {
          rethrow;
        }
        _uploads.remove(key);
        await _discard(upload);
        rethrow;
      }
    });
  }

  Future<void> discardUpload(String path, {required String session}) async {
    final key = (_target(path), session);
    await _serial(_active, key, () async {
      final upload = _uploads.remove(key);
      if (upload != null) await _discard(upload);
    });
  }

  Future<void> pauseUpload(String path, {String? session}) async {
    // Read the server offset on resume, after the caller cancels its request.
    _uploads[(_target(path), session)]?.reconcile = true;
  }

  Uri _target(String path) {
    if (!path.startsWith('/') ||
        !path.substring(1).split('/').every(isSafeFileName)) {
      throw ArgumentError('Enter a file path for the OpenCloud upload.');
    }
    return _davUri(path);
  }

  Future<void> _create(_TusUpload upload, CancelToken? cancelToken) async {
    final filename = upload.file.pathSegments.last;
    final headers = await _request(
      'POST',
      upload.parent,
      success: const {201},
      headers: {
        ..._tusHeaders,
        'Upload-Length': '${upload.totalSize}',
        'Upload-Metadata': 'filename ${base64.encode(utf8.encode(filename))}',
        Headers.contentLengthHeader: 0,
      },
      cancelToken: cancelToken,
    );
    if (upload.totalSize > 0) {
      upload.location = _uploadLocation(
        upload.parent,
        headers['location']?.singleOrNull,
      );
    }
  }

  Future<void> _patch(
    _TusUpload upload,
    int offset,
    Uint8List bytes,
    ProgressCallback? onSendProgress,
    CancelToken? cancelToken,
  ) async {
    final location = upload.location;
    if (location == null) return;
    if (upload.reconcile) {
      upload.reconcile = false;
      final headers = await _request(
        'HEAD',
        location,
        success: const {200, 204},
        headers: _tusHeaders,
        cancelToken: cancelToken,
      );
      if (_number(headers, 'upload-length') != upload.totalSize) {
        throw _uploadError('OpenCloud reports an unexpected upload length.');
      }
      final acknowledged = _number(headers, 'upload-offset');
      if (acknowledged == null ||
          acknowledged < upload.offset ||
          acknowledged > upload.totalSize) {
        throw _uploadError('OpenCloud reports an unexpected upload offset.');
      }
      upload.offset = acknowledged;
    }

    final accepted = upload.offset - offset;
    if (accepted < 0) {
      throw _uploadError('OpenCloud reports an unexpected upload offset.');
    }
    if (accepted >= bytes.length) {
      onSendProgress?.call(bytes.length, bytes.length);
      return;
    }

    final pending = Uint8List.sublistView(bytes, accepted);
    final headers = await _request(
      'PATCH',
      location,
      success: const {204},
      headers: {
        ..._tusHeaders,
        'Upload-Offset': '${upload.offset}',
        Headers.contentLengthHeader: pending.length,
        Headers.contentTypeHeader: 'application/offset+octet-stream',
      },
      bytes: pending,
      onSendProgress: onSendProgress == null
          ? null
          : (sent, _) => onSendProgress(accepted + sent, bytes.length),
      cancelToken: cancelToken,
    );
    final end = offset + bytes.length;
    if (_number(headers, 'upload-offset') != end) {
      throw _uploadError('OpenCloud reports an unexpected upload offset.');
    }
    upload.offset = end;
  }

  static int? _number(Headers headers, String name) =>
      int.tryParse(headers[name]?.singleOrNull ?? '', radix: 10);

  static Future<void> _serial<K>(
      Map<K, Future<void>> pending, K key, Future<void> Function() send) async {
    final previous = pending[key];
    final turn = Completer<void>();
    pending[key] = turn.future;
    try {
      if (previous != null) await previous;
      await send();
    } finally {
      turn.complete();
      if (identical(pending[key], turn.future)) unawaited(pending.remove(key));
    }
  }

  Future<void> _discard(_TusUpload upload) async {
    final location = upload.location;
    if (location != null && upload.offset < upload.totalSize) {
      await _delete(location, _tusHeaders);
    }
    if (!upload.overwrite) await _delete(upload.file, const {});
  }

  Future<void> _delete(Uri uri, Map<String, String> headers) async {
    final token = CancelToken();
    final timer = Timer(const Duration(seconds: 5), token.cancel);
    try {
      await _request('DELETE', uri,
          success: const {204}, headers: headers, cancelToken: token);
    } on DioException {
      // Preserve the original upload failure if cleanup fails.
    } finally {
      timer.cancel();
    }
  }

  static Uri _uploadLocation(Uri parent, String? value) {
    final reference = value == null ? null : Uri.tryParse(value);
    final location = reference == null ? null : parent.resolveUri(reference);
    if (location == null ||
        location.scheme != parent.scheme ||
        location.host != parent.host ||
        location.port != parent.port ||
        location.authority.contains('@') ||
        location.hasQuery ||
        location.hasFragment ||
        !_tusPath.hasMatch(location.path)) {
      throw const FormatException('OpenCloud supplies an invalid upload URL.');
    }
    return location;
  }

  static void _checkCanceled(CancelToken? token) {
    if (token?.isCancelled ?? false) {
      throw _uploadError(
        'OpenCloud upload canceled.',
        type: DioExceptionType.cancel,
      );
    }
  }

  Future<Headers> _request(
    String method,
    Uri uri, {
    required Set<int> success,
    Map<String, Object> headers = const {},
    Uint8List? bytes,
    ProgressCallback? onSendProgress,
    CancelToken? cancelToken,
  }) async {
    // Dio stores request details on the cancel token.
    CancelToken? requestToken;
    if (cancelToken != null) {
      final token = requestToken = CancelToken();
      if (cancelToken.isCancelled) {
        token.cancel();
      } else {
        unawaited(cancelToken.whenCancel.then((_) => requestToken?.cancel()));
      }
    }
    final Response<void> response;
    try {
      Future<Response<void>> send() {
        _checkCanceled(cancelToken);
        return _dio.requestUri<void>(
          uri,
          data: bytes == null ? null : uploadBody(bytes),
          options: Options(
            method: method,
            headers: {..._authHeaders(), ...headers},
            responseType: ResponseType.plain,
            receiveDataWhenStatusError: false,
            followRedirects: false,
            maxRedirects: 0,
          ),
          onSendProgress: onSendProgress,
          cancelToken: requestToken,
        );
      }

      // POST and PATCH bodies must never be replayed here.
      response = method == 'MOVE' || method == 'HEAD'
          ? await waitForOpenCloud(send)
          : await send();
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      // Restart if OpenCloud signals that the upload is pending or unavailable.
      final restart = status == 425 ||
          ((method == 'HEAD' || method == 'PATCH') &&
              const {404, 409, 410, 423}.contains(status));
      throw _uploadError('OpenCloud upload request error.',
          status: restart ? null : status, type: error.type);
    } catch (_) {
      throw _uploadError('OpenCloud upload request error.');
    } finally {
      requestToken = null;
    }
    if (!success.contains(response.statusCode)) {
      throw _uploadError('OpenCloud returns an unexpected upload status.',
          status: response.statusCode);
    }
    return response.headers;
  }

  // Request details can include a signed upload URL and credentials.
  static DioException _uploadError(
    String message, {
    int? status,
    DioExceptionType type = DioExceptionType.badResponse,
  }) {
    final request = RequestOptions(path: '');
    return DioException(
      requestOptions: request,
      type: type,
      message: message,
      response: status == null
          ? null
          : Response<void>(requestOptions: request, statusCode: status),
    );
  }
}

class _TusUpload {
  _TusUpload(Uri target, this.totalSize, this.overwrite, {String? stage}) {
    final directory = target.pathSegments.take(target.pathSegments.length - 1);
    parent = target.replace(pathSegments: [...directory, '']);
    file = overwrite
        ? target
        : target.replace(
            pathSegments: [
              ...directory,
              stage ?? '.ametsuyu-${const Uuid().v4()}',
            ],
          );
    if (!overwrite && file == target) {
      throw const FormatException('The upload stage matches its destination.');
    }
  }

  final int totalSize;
  final bool overwrite;
  late final Uri parent;
  late final Uri file;
  Uri? location;
  int offset = 0;
  int committedOffset = 0;
  bool reconcile = false;
  bool restored = false;
}
