import 'dart:async';

import 'package:flutter/services.dart';

import 'transfer_record.dart';

typedef _Transfer = ({
  bool isUpload,
  TransferStatus status,
  int size,
  double bytes
});
typedef _Summary = ({
  int uploads,
  int downloads,
  int percent,
  int bytesPerSecond
});

/// Reports one Android notification for the current batch of transfers.
class TransferNotifications {
  TransferNotifications({
    required Future<void> Function() onTimeout,
    MethodChannel channel = const MethodChannel('net.ametsuyu.files/transfers'),
    Duration Function()? elapsed,
  })  : _onTimeout = onTimeout,
        _channel = channel,
        _elapsed = elapsed {
    _channel.setMethodCallHandler(_handleCall);
  }

  static const _refreshInterval = Duration(seconds: 1);
  static const _idleGrace = Duration(milliseconds: 250);

  final Future<void> Function() _onTimeout;
  final MethodChannel _channel;
  final Duration Function()? _elapsed;
  final _clock = Stopwatch()..start();
  final _active = <String, _Transfer>{};

  Timer? _refreshTimer;
  Timer? _stopTimer;
  _Summary? _lastSummary;
  var _sampleStarted = Duration.zero;
  var _bytesSinceSample = 0.0;
  var _completedBytes = 0.0;
  final _samples = <({Duration end, int micros, double bytes})>[];
  var _disposed = false;

  Duration get _now => _elapsed?.call() ?? _clock.elapsed;

  void put(TransferRecord record) {
    if (_disposed) return;
    final id = record.id;
    final status = record.status;
    final previous = _active[id];
    final size = record.expectedFileSize;

    if (!status.isActive || status == TransferStatus.paused) {
      if (previous == null) return;
      _active.remove(id);
      if (status == TransferStatus.complete) {
        // Keep finished files in the byte totals until the batch ends.
        final completedSize = size >= 0 ? size : previous.size;
        if (completedSize > 0) {
          _completedBytes += completedSize;
          if (previous.size == completedSize &&
              previous.status == TransferStatus.running) {
            _bytesSinceSample += completedSize - previous.bytes;
          }
        }
      }
      if (_active.isEmpty) _stopTimer = Timer(_idleGrace, clear);
      return;
    }

    final progress = record.progress;
    final bytes =
        size > 0 && progress.isFinite ? size * progress.clamp(0.0, 1.0) : 0.0;
    if (status == TransferStatus.running &&
        previous != null &&
        previous.size == size &&
        bytes > previous.bytes) {
      _bytesSinceSample += bytes - previous.bytes;
    }
    _active[id] =
        (isUpload: record.isUpload, status: status, size: size, bytes: bytes);
    _stopTimer?.cancel();
    _stopTimer = null;

    if (_refreshTimer == null) {
      _sampleStarted = _now;
      _refreshTimer = Timer.periodic(_refreshInterval, (_) => _sample());
      _publish(0);
    }
  }

  void clear() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _stopTimer?.cancel();
    _stopTimer = null;
    _active.clear();
    _completedBytes = 0;
    _samples.clear();
    _bytesSinceSample = 0;
    if (_lastSummary != null) {
      _lastSummary = null;
      unawaited(_invoke('stop'));
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    clear();
    _channel.setMethodCallHandler(null);
    _clock.stop();
  }

  void _sample() {
    final now = _now;
    final microseconds = (now - _sampleStarted).inMicroseconds;
    // Socket buffers accept bursts. Average recent writes so a large upload
    // doesn't alternate between an inflated rate and zero every second.
    _samples.removeWhere((s) => now - s.end >= const Duration(seconds: 6));
    if (!_active.values.any((t) => t.status == TransferStatus.running)) {
      _samples.clear();
    } else if (microseconds > 0 &&
        (_bytesSinceSample > 0 || _samples.isNotEmpty)) {
      _samples.add((end: now, micros: microseconds, bytes: _bytesSinceSample));
    }
    var bytes = 0.0;
    var micros = 0;
    for (final sample in _samples) {
      bytes += sample.bytes;
      micros += sample.micros;
    }
    if (bytes == 0) _samples.clear();
    final bytesPerSecond = micros == 0
        ? 0
        : (bytes * Duration.microsecondsPerSecond / micros).round();
    _sampleStarted = now;
    _bytesSinceSample = 0;
    if (_active.isNotEmpty) _publish(bytesPerSecond);
  }

  void _publish(int bytesPerSecond) {
    var uploads = 0;
    var hasUnknownSize = false;
    var hasRunning = false;
    var total = _completedBytes;
    var transferred = _completedBytes;
    for (final transfer in _active.values) {
      if (transfer.isUpload) uploads++;
      if (transfer.status == TransferStatus.running) hasRunning = true;
      if (transfer.size < 0) {
        hasUnknownSize = true;
      } else {
        total += transfer.size;
        transferred += transfer.bytes;
      }
    }

    final summary = (
      uploads: uploads,
      downloads: _active.length - uploads,
      percent: hasUnknownSize
          ? -1
          : total == 0
              ? 0
              : (100 * transferred / total).round(),
      bytesPerSecond: hasRunning ? bytesPerSecond : 0,
    );
    if (summary == _lastSummary) return;
    _lastSummary = summary;
    unawaited(_invoke('update', {
      'uploads': summary.uploads,
      'downloads': summary.downloads,
      'percent': summary.percent,
      'bytesPerSecond': summary.bytesPerSecond,
    }));
  }

  Future<void> _invoke(String method, [Map<String, int>? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Transfers can continue when the notification service is unavailable.
    } on PlatformException {
      // Android can reject a service start after the app enters the background.
    }
  }

  Future<void> _handleCall(MethodCall call) async {
    if (call.method != 'timeout') throw MissingPluginException();
    try {
      await _onTimeout();
    } catch (_) {
      throw PlatformException(code: 'timeout_failed');
    }
  }
}
