import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'filebrowser_client.dart';
import 'opencloud_client.dart';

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

// Defer authorization until the cache asks for the image. The provider
// can outlive the access token or the account that opened the gallery.
final class _PreviewSession extends UnmodifiableMapView<String, String> {
  _PreviewSession(this.client) : super(const {});
  final OpenCloudClient client;
}

final class PreviewCache extends CacheManager with ImageCacheManager {
  PreviewCache()
      : super(Config(DefaultCacheManager.key,
            fileService:
                HttpFileService(httpClient: MediaClient(http.Client()))));

  static Map<String, String> headersFor(FileBrowserClient client) =>
      client is OpenCloudClient && client.oidcUserId != null
          ? _PreviewSession(client)
          : client.authHeaders;

  static Future<Map<String, String>?> resolve(
      String url, Map<String, String>? headers) async {
    if (headers is! _PreviewSession) return headers;
    final client = headers.client;
    final target = Uri.parse(url);
    if (target.queryParameters['preview'] != '1' ||
        !client.acceptsTransferUrl(url.split('?').first, upload: false) ||
        target.hasFragment) {
      throw const FormatException('Invalid OpenCloud preview address.');
    }
    return client.freshHeaders();
  }

  @override
  Stream<FileResponse> getFileStream(String url,
      {String? key,
      Map<String, String>? headers,
      bool withProgress = false}) async* {
    yield* super.getFileStream(url,
        key: key,
        headers: await resolve(url, headers),
        withProgress: withProgress);
  }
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
      {http.Client? client,
      void Function()? onSessionExpired,
      Future<Map<String, String>> Function()? freshHeaders}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final video = VideoStream._(server, MediaClient(client ?? http.Client()));
    server.listen((request) =>
        video._serve(request, source, headers, onSessionExpired, freshHeaders));
    return video;
  }

  Future<void> _serve(
      HttpRequest request,
      Uri source,
      Map<String, String> headers,
      void Function()? onSessionExpired,
      Future<Map<String, String>> Function()? freshHeaders) async {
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
        ..headers.addAll(await freshHeaders?.call() ?? headers)
        ..headers['accept-encoding'] = 'identity';
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null) upstream.headers[HttpHeaders.rangeHeader] = range;
      final data =
          await _client.send(upstream).timeout(const Duration(seconds: 30));
      if (data.statusCode == HttpStatus.unauthorized) onSessionExpired?.call();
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
