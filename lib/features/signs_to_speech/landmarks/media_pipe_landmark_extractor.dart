import 'dart:typed_data';
import 'dart:ui' show Rect;

// hand_detection re-exports these LiteRT camera-frame helpers, and importing
// them from the same barrel it exposes is what keeps one CameraFrame type.
import 'package:hand_detection/hand_detection.dart';

import '../capture/captured_frame.dart';
import 'hand_observation.dart';
import 'landmark_extractor.dart';

/// Hand landmark extraction backed by `hand_detection` (MediaPipe models on
/// LiteRT) in two-hand boxes-and-landmarks mode.
///
/// The package loads its model assets through `rootBundle` on the calling
/// isolate, which is the main isolate, and then runs inference in its own
/// worker isolate. That ordering is why construction is lazy and [extract] is
/// the first thing that touches it: the pipeline is only allowed to open
/// hardware after an explicit user action, and initialising inference on mount
/// would do real work before that action.
final class MediaPipeHandLandmarkExtractor implements LandmarkExtractor {
  MediaPipeHandLandmarkExtractor({
    this.maxDim = 640,
    this.maxHands = 2,
    this.detectorConfidence = 0.5,
    this.minLandmarkScore = 0.5,
  });

  /// Frames are downscaled to this long side before inference. Full-resolution
  /// frames cost bandwidth without adding accuracy, because the model input is
  /// far smaller. Landmarks are normalised by the downscaled size, so this does
  /// not move the features.
  final int maxDim;

  /// The product recognises one signer with at most two hands.
  final int maxHands;

  final double detectorConfidence;
  final double minLandmarkScore;

  HandDetector? _detector;
  Future<HandDetector>? _initializing;
  bool _disposed = false;

  @override
  Future<HandExtraction> extract(CapturedFrame frame) async {
    final detector = await _ensureDetector();
    final size = detectionSize(
      width: frame.width,
      height: frame.height,
      rotation: frame.rotation,
      maxDim: maxDim,
    );
    if (size.width <= 0 || size.height <= 0) return HandExtraction.empty;

    final cameraFrame = prepareCameraFrame(
      width: frame.width,
      height: frame.height,
      planes: <CameraPlane>[
        for (final plane in frame.planes)
          (
            bytes: plane.bytes,
            rowStride: plane.bytesPerRow,
            pixelStride: plane.bytesPerPixel ?? 1,
          ),
      ],
      rotation: frame.rotation,
      // Packed single-plane camera frames are BGRA here; the YUV paths ignore
      // this flag. RGBA would need a deliberate new platform path, not a guess
      // from an unknown format.
      isBgra: true,
    );
    if (cameraFrame == null) {
      // Unsupported plane layout. Reporting no hands is honest; guessing a
      // colour conversion would shift every landmark and corrupt features
      // silently.
      return HandExtraction.empty;
    }

    final hands = await detector.detectFromCameraFrame(
      cameraFrame,
      maxDim: maxDim,
    );
    return _toExtraction(hands, size.width, size.height);
  }

  HandExtraction _toExtraction(
    List<Hand> hands,
    double imageWidth,
    double imageHeight,
  ) {
    final observations = <HandObservation>[];
    for (final hand in hands) {
      final side = switch (hand.handedness) {
        Handedness.left => HandSide.left,
        Handedness.right => HandSide.right,
        null => null,
      };
      // Without a handedness label there is no slot to put the hand in, and
      // guessing from position is exactly the silent identity swap the
      // contract forbids.
      if (side == null) continue;
      if (!hand.hasLandmarks) continue;
      if (hand.landmarks.length != handLandmarkCount) continue;

      final coordinates = Float32List(handLandmarkCount * 2);
      for (var index = 0; index < handLandmarkCount; index++) {
        final landmark = hand.landmarks[index];
        coordinates[index * 2] = landmark.x / imageWidth;
        coordinates[index * 2 + 1] = landmark.y / imageHeight;
      }

      final box = hand.boundingBox;
      observations.add(
        HandObservation(
          side: side,
          coordinates: coordinates,
          score: hand.score,
          imageWidth: imageWidth.round(),
          imageHeight: imageHeight.round(),
          boundingBox: Rect.fromLTRB(box.left, box.top, box.right, box.bottom),
        ),
      );
    }

    return HandExtraction(
      hands: observations,
      imageWidth: imageWidth.round(),
      imageHeight: imageHeight.round(),
    );
  }

  Future<HandDetector> _ensureDetector() {
    if (_disposed) {
      throw StateError('extract() called after dispose()');
    }
    final ready = _detector;
    if (ready != null) return Future<HandDetector>.value(ready);
    return _initializing ??= _createDetector().whenComplete(() {
      // A failed initialisation must not poison every later attempt: the screen
      // may retry after the user grants permission or frees memory.
      if (_detector == null) _initializing = null;
    });
  }

  Future<HandDetector> _createDetector() async {
    final detector = await HandDetector.create(
      mode: HandMode.boxesAndLandmarks,
      landmarkModel: HandLandmarkModel.full,
      detectorConf: detectorConfidence,
      minLandmarkScore: minLandmarkScore,
      maxDetections: maxHands,
      // MediaPipe-style tracking: re-running the palm detector every frame
      // makes the boxes jitter and drops hands during motion. Tracking follows
      // each hand's landmark-derived ROI and only runs the detector to find new
      // hands.
      enableTracking: true,
      interpreterPoolSize: 1,
    );
    if (_disposed) {
      await detector.dispose();
      throw StateError('disposed while the detector was initialising');
    }
    _detector = detector;
    return detector;
  }

  @override
  Future<void> resetTracking() async {
    final detector = _detector;
    if (detector == null) return;
    await detector.resetTracking();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final detector = _detector;
    _detector = null;
    _initializing = null;
    await detector?.dispose();
  }
}
