import 'package:flutter_tts/flutter_tts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/camera_landmark_preview.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/camera_landmark_source.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/capture_lifecycle.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';
import 'package:sign_language_translator/features/signs_to_speech/data/transcript_controller.dart';
import 'package:sign_language_translator/features/signs_to_speech/data/tts_adapter.dart';
import 'package:sign_language_translator/features/signs_to_speech/factories.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/recognition_engine.dart';
import 'package:sign_language_translator/features/signs_to_speech/ui/signs_to_speech_screen.dart';

/// Entry point for the signs-to-speech mode.
///
/// The original keyboard screen lives on as the default surface of
/// [SignsToSpeechScreen]: the same 26 image tiles, SPACE, and ZoomScreen
/// long-press reference, now sharing one editable transcript with the camera.
/// Mounting this widget never starts capture; the camera only starts from the
/// screen's explicit Camera action.
///
/// Dependencies default to the frozen factory seams, which now resolve to the
/// real camera pipeline and the bundled classifier. Tests inject a landmark
/// source, a recogniser, or a [Tts] implementation without changing this call
/// site.
class SignsToSpeechTranslator extends StatefulWidget {
  const SignsToSpeechTranslator({
    super.key,
    this.landmarkSource,
    this.recognizer,
    this.tts,
    this.initialSurface = SignsToSpeechSurface.keyboard,
    this.cameraPreview,
    this.enableCamera = false,
  });

  /// Overrides the camera/landmark seam. Tests inject a fake or a recorded
  /// source here.
  final LandmarkSource? landmarkSource;

  /// Overrides the classifier seam.
  final Recognizer? recognizer;

  /// Overrides speech output; production uses `flutter_tts` behind the [Tts]
  /// port so availability is checked before anything is spoken.
  final Tts? tts;

  final SignsToSpeechSurface initialSurface;

  /// Overrides the preview widget. By default the preview is derived from the
  /// camera source this screen created (see [_SignsToSpeechTranslatorState]),
  /// so the overlay always reads the same instance the recogniser does.
  final Widget? cameraPreview;

  /// Camera controls stay hidden for the shipping keyboard surface until the
  /// camera mode is deliberately enabled by a route or integration host.
  final bool enableCamera;

  @override
  State<SignsToSpeechTranslator> createState() =>
      _SignsToSpeechTranslatorState();
}

class _SignsToSpeechTranslatorState extends State<SignsToSpeechTranslator> {
  late FlutterTts flutterTts;
  late SignsToSpeechController _controller;
  late LandmarkSource _source;

  @override
  void initState() {
    super.initState();
    initTts();
    _source = widget.landmarkSource ?? createLandmarkSource();
    _controller = SignsToSpeechController(
      engine: RecognitionEngine(
        source: _source,
        recognizer: widget.recognizer ?? createRecognizer(),
      ),
      tts: widget.tts ?? FlutterTtsAdapter(flutterTts: flutterTts),
    );
  }

  void initTts() {
    flutterTts = FlutterTts();
  }

  /// The overlay preview for the source this screen owns.
  ///
  /// Only the real camera source can render one; a recorded or fake source has
  /// no preview, and then the panel shows status and controls only rather than
  /// an empty video frame. The widget never starts capture itself.
  Widget? _preview() {
    final injected = widget.cameraPreview;
    if (injected != null) {
      return injected;
    }
    final source = _source;
    if (source is CameraLandmarkSource) {
      return CameraLandmarkPreview(source: source);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    // Stopping on pause lives here rather than in the screen so it stays true
    // for any host of the camera source, including a future route that mounts
    // this screen without MainScaffold.
    return CaptureLifecycleScope(
      source: _source,
      child: SignsToSpeechScreen(
        controller: _controller,
        initialSurface: widget.initialSurface,
        cameraPreview: _preview(),
        showSurfaceSwitch: widget.enableCamera,
      ),
    );
  }
}
