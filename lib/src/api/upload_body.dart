import 'dart:math' as math;
import 'dart:typed_data';

/// Report progress within a server chunk without copying the payload.
Stream<Uint8List> uploadBody(Uint8List bytes) {
  const block = 64 * 1024;
  Iterable<Uint8List> blocks() sync* {
    if (bytes.isEmpty) yield bytes;
    for (var i = 0; i < bytes.length; i += block) {
      yield Uint8List.sublistView(bytes, i, math.min(i + block, bytes.length));
    }
  }

  return Stream.fromIterable(blocks());
}
