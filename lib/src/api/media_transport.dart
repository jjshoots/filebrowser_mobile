import 'dart:async';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

/// Keep authenticated requests on the server you selected.
final class MediaClient extends http.BaseClient {
  MediaClient(this._client);
  final http.Client _client;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.followRedirects = false;
    return _client.send(request);
  }

  @override
  void close() => _client.close();
}

final class PreviewCache extends CacheManager with ImageCacheManager {
  PreviewCache()
      : super(Config(DefaultCacheManager.key,
            fileService:
                HttpFileService(httpClient: MediaClient(http.Client()))));
}

/// Media3 follows redirects with the original headers. Give it access to one
/// video through a temporary loopback URL and keep the server token in Dart.
final class VideoStream {
  VideoStream._(this._server, this._client)
      : url = Uri.http('127.0.0.1:${_server.port}', '/${const Uuid().v4()}');

  final HttpServer _server;
  final MediaClient _client;
  final Uri url;

  static Future<VideoStream> open(Uri source, Map<String, String> headers,
      {http.Client? client}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final video = VideoStream._(server, MediaClient(client ?? http.Client()));
    server.listen((request) => video._serve(request, source, headers));
    return video;
  }

  Future<void> _serve(
      HttpRequest request, Uri source, Map<String, String> headers) async {
    final response = request.response;
    final stop = Completer<void>();
    unawaited(response.done
        .then<void>((_) => stop.complete(), onError: (_) => stop.complete()));
    var started = false;
    try {
      if (request.uri.toString() != url.path ||
          request.headers.value(HttpHeaders.hostHeader) != url.authority ||
          request.headers['origin'] != null ||
          (request.method != 'GET' && request.method != 'HEAD')) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final upstream = http.AbortableRequest(request.method, source,
          abortTrigger: stop.future)
        ..headers.addAll(headers)
        ..headers['accept-encoding'] = 'identity';
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null) upstream.headers[HttpHeaders.rangeHeader] = range;
      final data =
          await _client.send(upstream).timeout(const Duration(seconds: 30));
      if (data.statusCode != 200 && data.statusCode != 206) {
        await data.stream.listen(null).cancel();
        response.statusCode =
            data.statusCode == 416 ? 416 : HttpStatus.badGateway;
        if (data.statusCode == 416 && data.headers['content-range'] != null) {
          response.headers.set('content-range', data.headers['content-range']!);
        }
        return;
      }
      response.statusCode = data.statusCode;
      response.headers.set('cache-control', 'no-store');
      for (final name in ['content-type', 'content-range', 'accept-ranges']) {
        final value = data.headers[name];
        if (value != null) response.headers.set(name, value);
      }
      if (data.contentLength != null) {
        response.contentLength = data.contentLength!;
      }
      started = true;
      await response.addStream(data.stream);
    } catch (_) {
      if (!started) response.statusCode = HttpStatus.badGateway;
    } finally {
      try {
        await response.close();
      } on Exception {
        // Seeking can close the previous request before its last byte arrives.
      }
    }
  }

  Future<void> close() async {
    _client.close();
    await _server.close(force: true);
  }
}
