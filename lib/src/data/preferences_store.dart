import 'package:shared_preferences/shared_preferences.dart';

import '../api/models.dart';

/// SharedPreferences-backed store for lightweight, non-secret UI preferences.
///
/// Secrets (credentials, JWT) live in `SecureStore`; this holds only durable
/// view state. Kept intentionally small — later milestones extend it with
/// view-mode, last-path, etc. by adding a key + typed getter/setter pair.
class PreferencesStore {
  PreferencesStore(this._prefs);

  /// Convenience async constructor that resolves the shared instance.
  static Future<PreferencesStore> create() async =>
      PreferencesStore(await SharedPreferences.getInstance());

  final SharedPreferences _prefs;

  String? get transferOwner => _prefs.getString('transfer_owner');

  Future<void> setTransferOwner(String owner) async {
    await _prefs.setString('transfer_owner', owner);
  }

  bool get needsTransferCleanup =>
      _prefs.getBool('needs_transfer_cleanup') ?? false;

  Future<void> setNeedsTransferCleanup(bool value) async {
    if (!await _prefs.setBool('needs_transfer_cleanup', value)) {
      throw StateError('Could not save the transfer session.');
    }
  }

  bool get gridView => _prefs.getBool('pref_grid_view') ?? false;

  Future<void> setGridView(bool grid) async {
    await _prefs.setBool('pref_grid_view', grid);
  }

  static const _kSortKey = 'pref_sort_key';
  static const _kSortAsc = 'pref_sort_asc';
  static const _kDownloadDir = 'pref_download_dir';
  static const _kSourceName = 'pref_source_name';

  /// Persisted sort column (defaults to [SortKey.name]).
  SortKey get sortKey {
    final raw = _prefs.getString(_kSortKey);
    return SortKey.values.firstWhere(
      (k) => k.name == raw,
      orElse: () => SortKey.name,
    );
  }

  /// Persisted sort direction (defaults to ascending).
  bool get sortAscending => _prefs.getBool(_kSortAsc) ?? true;

  /// Both sort dimensions as a record, with the defaults applied.
  ({SortKey key, bool ascending}) get sort =>
      (key: sortKey, ascending: sortAscending);

  /// Persists the sort preference. Returns once both writes complete.
  Future<void> setSort(SortKey key, bool ascending) async {
    await _prefs.setString(_kSortKey, key.name);
    await _prefs.setBool(_kSortAsc, ascending);
  }

  /// The last download save-location the user picked (an absolute device path
  /// from the SAF directory picker), or null when none has been chosen — in
  /// which case downloads land in the app's private storage. Empty strings are
  /// normalised to null so a cleared value behaves like "never set".
  String? get downloadDir {
    final v = _prefs.getString(_kDownloadDir);
    return (v == null || v.isEmpty) ? null : v;
  }

  /// Persists (or, with a null/empty [dir], clears) the default download
  /// save-location offered for subsequent downloads.
  Future<void> setDownloadDir(String? dir) async {
    if (dir == null || dir.isEmpty) {
      await _prefs.remove(_kDownloadDir);
    } else {
      await _prefs.setString(_kDownloadDir, dir);
    }
  }

  /// The browsing source the user last selected, or null when none has been
  /// chosen yet. Restored on launch/relogin and injected into the client before
  /// any browsing. Empty strings normalise to null.
  String? get sourceName {
    final v = _prefs.getString(_kSourceName);
    return (v == null || v.isEmpty) ? null : v;
  }

  /// Persists (or, with a null/empty [name], clears) the selected source.
  Future<void> setSourceName(String? name) async {
    if (name == null || name.isEmpty) {
      await _prefs.remove(_kSourceName);
    } else {
      await _prefs.setString(_kSourceName, name);
    }
  }
}
