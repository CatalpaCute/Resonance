import '../localization/app_strings.dart';

/// Shared presentation state for commands that affect the whole workspace.
class ReaderActivity {
  ReaderActivity(this._ready, this._strings, this.changed);
  final bool Function() _ready;
  final AppStrings Function() _strings;
  final void Function() changed;
  bool get ready => _ready();
  AppStrings get strings => _strings();
  int _running = 0;
  bool get busy => _running > 0;
  String? status;
  String? error;

  Future<void> run(
    String? message,
    Future<void> Function() action, {
    String Function(Object)? describeError,
  }) async {
    if (!ready) return;
    error = null;
    if (message != null) status = message;
    _running++;
    changed();
    try {
      await action();
    } catch (exception) {
      error = describeError?.call(exception) ?? exception.toString();
    } finally {
      _running--;
      changed();
    }
  }
}
