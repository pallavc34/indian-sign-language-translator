import 'dart:typed_data';

/// Raw classifier access: one `[1, 88]` float32 input, 35 float32 logits out.
///
/// This is an implementation detail behind [Recognizer]. Keeping it separate
/// from the frozen contract lets the loader be faked in tests without any
/// native runtime, while production code still has exactly one inference path.
abstract interface class SignLogitsModel {
  /// Model card version reported on every [RecognitionResult].
  String get modelVersion;

  /// Loads weights. Throws `SignsToSpeechUnavailable` when the asset is absent
  /// or does not match the documented tensor contract.
  Future<void> load();

  /// Runs one inference over a Contract 1 vector.
  Future<Float32List> logits(Float32List input);

  /// Releases native resources. Safe to call more than once.
  Future<void> dispose();
}
