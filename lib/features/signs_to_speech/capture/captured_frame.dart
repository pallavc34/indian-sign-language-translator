import 'dart:typed_data';

import 'package:flutter_litert/flutter_litert.dart' show CameraFrameRotation;

/// Pixel layouts the camera plugin hands us.
///
/// Only the layouts the detector can convert are listed; anything else is
/// [unknown] and the extractor reports "no hands" for the frame rather than
/// guessing a colour conversion that would shift every landmark.
enum PixelFormat {
  /// Multi-plane YUV 4:2:0, the Android and iOS camera default.
  yuv420,

  /// Semi-planar NV21, which some Android devices report instead.
  nv21,

  /// Packed 32-bit BGRA (single plane).
  bgra8888,

  /// Anything not recognised.
  unknown,
}

/// One colour plane of a captured frame.
///
/// The bytes are referenced, not copied: the camera plugin owns them until the
/// next frame, and the extractor packs them into an isolate message in the same
/// turn it receives them.
final class FramePlane {
  const FramePlane({
    required this.bytes,
    required this.bytesPerRow,
    this.bytesPerPixel,
  });

  final Uint8List bytes;
  final int bytesPerRow;
  final int? bytesPerPixel;
}

/// A camera frame before hand extraction, still in sensor layout.
///
/// This is deliberately camera-agnostic: it carries the plane descriptors and
/// the rotation that makes the frame upright, so the extractor can rebuild a
/// LiteRT camera frame without importing `package:camera`. [timestampUs] is the
/// capture time; dwell and re-arm decisions are timestamp-based so processing
/// latency cannot stretch them.
final class CapturedFrame {
  const CapturedFrame({
    required this.width,
    required this.height,
    required this.planes,
    required this.format,
    required this.rotation,
    required this.isFrontCamera,
    required this.timestampUs,
  });

  /// Dimensions before [rotation] is applied.
  final int width;
  final int height;

  final List<FramePlane> planes;
  final PixelFormat format;

  /// Quarter-turns needed to present the frame upright, or null when the
  /// sensor already delivers it upright for the current device orientation.
  final CameraFrameRotation? rotation;

  /// Whether the sensor is the front camera. Only the preview uses this;
  /// landmarks and handedness are never mirrored because of it.
  final bool isFrontCamera;

  final int timestampUs;

  @override
  String toString() =>
      'CapturedFrame(${width}x$height, ${format.name}, '
      'rotation: ${rotation?.name ?? 'none'}, timestampUs: $timestampUs)';
}
