import 'dart:async';
import 'dart:typed_data';

import 'package:filebrowser_mobile/src/data/local_tree.dart';

/// In-memory [LocalTree] for unit tests: files are byte lists keyed by URI.
///
/// It can also break the contract on purpose, to test that callers do not
/// trust it: [readError] makes every read throw, [shortBy] makes reads return
/// fewer bytes than asked. With [holdReads] (or [holdSizes]) set, each read
/// (or size) call waits on a [Completer] in [heldReads] (or [heldSizes]), so a
/// test decides when, and whether with an error, the call returns.
class FakeLocalTree implements LocalTree {
  FakeLocalTree({Map<Uri, List<int>>? files})
      : files = {
          for (final e in (files ?? const <Uri, List<int>>{}).entries)
            e.key: Uint8List.fromList(e.value),
        };

  /// File contents by URI; tests may replace an entry to change a file.
  final Map<Uri, Uint8List> files;

  LocalTreeRoot? pickResult;
  List<LocalTreeFile> listing = const [];

  Object? readError;
  int shortBy = 0;
  bool holdReads = false;
  final List<Completer<void>> heldReads = [];
  bool holdSizes = false;
  final List<Completer<void>> heldSizes = [];

  /// The `before` argument of every [releaseGrants] call.
  final List<DateTime> releases = [];

  @override
  Future<LocalTreeRoot?> pick() async => pickResult;

  /// When set, [list] waits for it before answering.
  Completer<void>? listGate;

  @override
  Future<List<LocalTreeFile>> list(Uri root) async {
    await listGate?.future;
    return listing;
  }

  int? modifiedTime = 1;

  @override
  Future<int?> modified(Uri file) async => modifiedTime;

  @override
  Future<int> size(Uri file) async {
    // Measured when called, as a provider would, then held.
    final size = _bytes(file).length;
    if (holdSizes) {
      final gate = Completer<void>();
      heldSizes.add(gate);
      await gate.future;
    }
    return size;
  }

  @override
  Future<Uint8List> read(Uri file,
      {required int offset, required int length}) async {
    if (holdReads) {
      final gate = Completer<void>();
      heldReads.add(gate);
      await gate.future;
    }
    final error = readError;
    if (error != null) throw error;
    final bytes = _bytes(file);
    final end = (offset + length - shortBy).clamp(offset, bytes.length);
    return Uint8List.sublistView(bytes, offset, end);
  }

  @override
  Future<void> releaseGrants({required DateTime before}) async =>
      releases.add(before);

  Uint8List _bytes(Uri file) =>
      files[file] ?? (throw LocalTreeException('no such file: $file'));
}
