import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'captured_frame.dart';

/// What the screen needs to show a live camera preview.
///
/// [build] wraps the overlay in the preview widget instead of exposing a bare
/// texture: the camera plugin decides its own aspect ratio and rotation, and
/// the overlay has to live inside exactly that rect. [CameraPreviewSpec.mirror]
/// is a display instruction only. The camera texture arrives unmirrored, so the
/// preview and the landmark overlay are mirrored together to feel like a
/// mirror; the landmark vectors that leave this layer are never mirrored, which
/// keeps handedness from being flipped twice.
final class CameraPreviewSpec {
  const CameraPreviewSpec({required this.build, required this.mirror});

  /// Wraps [overlay] in a preview sized to the camera texture.
  final Widget Function(Widget overlay) build;

  /// Whether the preview should be mirrored horizontally.
  final bool mirror;
}

/// A source of raw camera frames.
///
/// A-private: the product only sees normalised `LandmarkFrame`s. The camera is
/// optional hardware, so [start] throws `SignsToSpeechUnavailable` when it
/// cannot open rather than degrading into a fake stream.
abstract interface class FrameSource {
  /// Raw frames in capture order. Subscribe before [start]: the stream does not
  /// replay.
  Stream<CapturedFrame> get frames;

  /// Preview state for the screen, or null while the camera is closed.
  ValueListenable<CameraPreviewSpec?> get preview;

  Future<void> start();

  /// Stops streaming and releases the camera.
  Future<void> stop();

  Future<void> dispose();
}
