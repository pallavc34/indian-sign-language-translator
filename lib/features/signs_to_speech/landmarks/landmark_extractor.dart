import '../capture/captured_frame.dart';
import 'hand_observation.dart';

/// Turns one captured frame into hand observations.
///
/// A-private: this is the only place that knows about the detector and its
/// model assets. Implementations return coordinates in upright, unmirrored
/// image space; they must not mirror anything, because the preview already does
/// that for display.
abstract interface class LandmarkExtractor {
  /// Extracts hands from [frame]. An empty result is a normal answer (nobody is
  /// signing); a thrown error is a failed frame, which the pipeline reports
  /// rather than papering over.
  Future<HandExtraction> extract(CapturedFrame frame);

  /// Forgets cross-frame tracking state. Call between independent inputs so a
  /// stale region of interest is not reused, and on every capture stop.
  Future<void> resetTracking();

  Future<void> dispose();
}
