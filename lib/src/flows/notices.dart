import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/constants.dart';

/// What the plugin tells the user: a toast for a line, a dialog for more,
/// since a toast goes before a longer text can be read.
class Notices {
  const Notices(this._window);

  final LumideWindow _window;

  /// The longest message that still shows as a toast.
  static const toastLength = 100;

  /// Whether [message] fits a toast.
  static bool fitsToast(String message) =>
      message.length <= toastLength && !message.contains('\n');

  /// Shows [message] in a toast, or in a dialog when it doesn't fit one.
  Future<void> say(
    String message, {
    MessageType type = MessageType.info,
  }) async {
    if (fitsToast(message)) {
      await _window.showMessage(message, title: pluginName, type: type);
      return;
    }
    await _window.showConfirmDialog(message, title: pluginName);
  }

  /// Shows [message], which ends in a question, in a dialog, and runs
  /// [onYes] when the user agrees.
  Future<void> ask(String message, Future<void> Function() onYes) async {
    if (await _window.showConfirmDialog(message, title: pluginName)) {
      await onYes();
    }
  }
}
