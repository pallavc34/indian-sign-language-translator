import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';

/// Deterministic [Tts] that records commands instead of speaking.
///
/// [commands] keeps cross-command order (`speak:…`, `stop`, `dispose`) because
/// interrupt/re-speak bugs are ordering bugs, not text bugs. No platform
/// channel, voice download, or audio focus is involved.
final class FakeTts implements Tts {
  FakeTts({this.available = true, this.speakError});

  /// Mirrors "an installed English voice can speak offline".
  ///
  /// When false, [speak] throws: callers must check [isAvailable] first, which
  /// is exactly the production requirement to show the download hint rather
  /// than silently claiming speech.
  final bool available;

  /// When set, [speak] throws this after recording the availability check.
  Object? speakError;

  /// Texts accepted by [speak], in order.
  final List<String> spoken = <String>[];

  /// Every command in call order: `speak:<text>`, `stop`, `dispose`.
  final List<String> commands = <String>[];

  int availabilityChecks = 0;
  int stopCalls = 0;
  int disposeCalls = 0;

  bool _disposed = false;

  bool get isDisposed => _disposed;
  int get speakCalls => spoken.length;

  @override
  Future<bool> isAvailable() async {
    availabilityChecks++;
    return available;
  }

  @override
  Future<void> speak(String text) async {
    if (_disposed) {
      throw StateError('speak() called after dispose()');
    }
    if (!available) {
      throw StateError(
        'speak() called without an offline English voice; check '
        'isAvailable() first',
      );
    }
    if (speakError != null) {
      throw speakError!;
    }
    spoken.add(text);
    commands.add('speak:$text');
  }

  @override
  Future<void> stop() async {
    if (_disposed) {
      throw StateError('stop() called after dispose()');
    }
    stopCalls++;
    commands.add('stop');
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    if (_disposed) {
      return;
    }
    _disposed = true;
    commands.add('dispose');
  }
}
