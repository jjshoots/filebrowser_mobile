import 'package:dio/dio.dart';

/// OpenCloud can return HTTP 425 while it finalizes a copy or a staged upload.
const pendingDelays = [
  Duration(milliseconds: 200),
  Duration(milliseconds: 400),
  Duration(milliseconds: 800),
];

/// Retry only requests that the server explicitly rejected as too early.
Future<T> waitForOpenCloud<T>(Future<T> Function() request) async {
  for (var attempt = 0;; attempt++) {
    try {
      return await request();
    } on DioException catch (error) {
      if (error.response?.statusCode != 425 ||
          attempt >= pendingDelays.length) {
        rethrow;
      }
      await Future<void>.delayed(pendingDelays[attempt]);
    }
  }
}
