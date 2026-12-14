import 'dart:typed_data';
import '../../localization/app_strings.dart';
import '../../services/json_store.dart';

enum LibraryStartupState { loading, migrating, ready, recoveryRequired }

class LibraryLifecycle {
  LibraryLifecycle(
    this._store, {
    required this.changed,
    required this.strings,
    required this.restoreState,
    required this.onReady,
  });
  final JsonStore _store;
  final void Function() changed;
  final AppStrings Function() strings;
  final Future<void> Function(PersistedReaderState) restoreState;
  final Future<void> Function() onReady;
  bool _disposed = false;
  void dispose() {
    _disposed = true;
  }

  LibraryStartupState _startupState = LibraryStartupState.loading;
  Future<void>? _initialization;
  String? _startupError;
  LibraryStartupState get startupState => _startupState;
  String? get startupError => _startupError;
  bool get isReady => !_disposed && _startupState == LibraryStartupState.ready;
  Future<void> initialize() {
    final pending = _initialization;
    if (pending != null) return pending;
    if (isReady || _startupState == LibraryStartupState.migrating) {
      return Future.value();
    }
    _startupState = LibraryStartupState.loading;
    return _initialization = Future.microtask(_initialize).whenComplete(() {
      _initialization = null;
    });
  }

  Future<void> _initialize() async {
    if (_disposed) return;
    _startupError = null;
    changed();
    try {
      final persisted = await _store.load(
        onMigration: () {
          _startupState = LibraryStartupState.migrating;
          changed();
        },
      );
      if (_disposed) return;
      await restoreState(persisted);
      if (_disposed) return;
      await _store.finishStartup();
      _startupState = LibraryStartupState.ready;
    } catch (error) {
      if (_disposed) return;
      _startupError = strings().initializationFailed(error);
      try {
        await _store.enterRecovery();
      } catch (markerError) {
        _startupError = '$_startupError\n$markerError';
      }
      _startupState = LibraryStartupState.recoveryRequired;
    }
    changed();
    if (isReady) await onReady();
  }

  Future<Uint8List> exportRawLibrary() {
    if (_startupState != LibraryStartupState.recoveryRequired) {
      throw StateError('Library recovery is not active.');
    }
    return _store.exportRawLibrary();
  }

  Future<void> restoreLibraryBackup(Uint8List bytes) async {
    if (_startupState != LibraryStartupState.recoveryRequired) return;
    _startupState = LibraryStartupState.migrating;
    changed();
    try {
      await _store.restoreLibraryBackup(bytes);
    } catch (error) {
      _startupState = LibraryStartupState.recoveryRequired;
      changed();
      rethrow;
    }
    _startupState = LibraryStartupState.loading;
    await initialize();
  }
}
