import 'capture/camera_landmark_source.dart';
import 'contracts.dart';
import 'recognizer/signs_recognizer.dart';

/// Builds the landmark source the camera mode runs against.
///
/// The default is the real sensing pipeline: `camera` frames go through the
/// bundled hand detector and come out as Contract 1 vectors. Constructing it
/// opens nothing — [LandmarkSource.start] does, and only the screen's explicit
/// Camera action calls that. Pass [implementation] to inject a recorded source
/// or a fake without changing call sites.
LandmarkSource createLandmarkSource({LandmarkSource? implementation}) {
  return implementation ?? CameraLandmarkSource();
}

/// Builds the classifier the product runtime runs against.
///
/// The default loads the bundled 35-class asset through the LiteRT runtime.
/// Load failures surface as [SignsToSpeechUnavailable] at [Recognizer.load],
/// which the engine turns into an unavailable status while the keyboard keeps
/// working. Tests inject [implementation]; nothing else invents labels.
Recognizer createRecognizer({Recognizer? implementation}) {
  return implementation ?? createTfliteSignsRecognizer();
}

/// Explicit "this build has no camera pipeline" [LandmarkSource].
///
/// No factory returns it any more, but keep it: it is the honest answer for a
/// build or a platform where capture is deliberately omitted, and it lets a
/// test assert the keyboard-only degradation path without a fake camera.
/// [start] throws [SignsToSpeechUnavailable] and [frames] carries the same error
/// so a consumer that subscribes before starting still sees the reason. It holds
/// no camera handle and has no timers.
final class UnavailableLandmarkSource implements LandmarkSource {
  const UnavailableLandmarkSource({
    this.reason = 'Camera capture is not available in this build.',
  });

  final String reason;

  @override
  Stream<LandmarkFrame> get frames =>
      Stream<LandmarkFrame>.error(SignsToSpeechUnavailable(reason));

  @override
  Future<void> start() async => throw SignsToSpeechUnavailable(reason);

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

/// Explicit "this build has no model asset" [Recognizer].
///
/// No factory returns it any more. It exists as the unavailable state a build
/// without the licensed asset can choose, and no weights are added to the
/// repository. [load] and [classify] throw [SignsToSpeechUnavailable].
final class UnavailableRecognizer implements Recognizer {
  const UnavailableRecognizer({
    this.reason = 'No signs-to-speech model is bundled in this build.',
  });

  final String reason;

  @override
  Future<void> load() async => throw SignsToSpeechUnavailable(reason);

  @override
  Future<RecognitionResult> classify(PoseWindow window) async =>
      throw SignsToSpeechUnavailable(reason);

  @override
  Future<void> dispose() async {}
}
