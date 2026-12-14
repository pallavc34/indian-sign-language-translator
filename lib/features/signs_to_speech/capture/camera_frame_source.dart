import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_litert/flutter_litert.dart' show rotationForFrame;

import '../contracts.dart';
import 'captured_frame.dart';
import 'frame_source.dart';

/// The real camera behind the sensing pipeline.
///
/// Opens one camera, streams raw frames, and tags each one with the quarter-turn
/// that makes it upright for the current device orientation. Rotation is derived
/// from the package's `rotationForFrame`, not hand-rolled, because the Android
/// sign flip for the front camera is easy to get wrong and a wrong sign puts
/// every landmark in the wrong quadrant.
///
/// Capture only starts in [start], which the screen calls from an explicit user
/// action. Nothing here opens the camera on construction or on mount.
final class CameraFrameSource implements FrameSource {
  CameraFrameSource({
    this.lensDirection = CameraLensDirection.front,
    this.resolutionPreset = ResolutionPreset.medium,
    this.imageFormatGroup = ImageFormatGroup.yuv420,
  });

  /// Which camera to open. The front camera is the signing-camera default: the
  /// signer sees their own hands.
  final CameraLensDirection lensDirection;
  final ResolutionPreset resolutionPreset;

  /// YUV 4:2:0 avoids the Android JPEG fallback, which would deliver encoded
  /// stills instead of raw planes.
  final ImageFormatGroup imageFormatGroup;

  /// Synchronous broadcast: the pipeline's single-slot gate must see a frame in
  /// the same turn the camera delivers it, otherwise frames pile up in the
  /// stream buffer and latency grows even though only one is processed.
  final StreamController<CapturedFrame> _frames =
      StreamController<CapturedFrame>.broadcast(sync: true);

  final ValueNotifier<CameraPreviewSpec?> _preview =
      ValueNotifier<CameraPreviewSpec?>(null);

  CameraDescription? _description;
  CameraController? _controller;
  bool _started = false;
  bool _disposed = false;

  @override
  Stream<CapturedFrame> get frames => _frames.stream;

  @override
  ValueListenable<CameraPreviewSpec?> get preview => _preview;

  bool get isStarted => _started;

  @override
  Future<void> start() async {
    if (_disposed) {
      throw StateError('start() called after dispose()');
    }
    if (_started) return;

    final List<CameraDescription> cameras;
    try {
      cameras = await availableCameras();
    } on CameraException catch (error) {
      throw _unavailable(error);
    }
    if (_disposed) return;
    if (cameras.isEmpty) {
      throw const SignsToSpeechUnavailable(
        'No camera is available on this device.',
      );
    }

    final description = _selectCamera(cameras);
    final controller = CameraController(
      description,
      resolutionPreset,
      enableAudio: false,
      imageFormatGroup: imageFormatGroup,
    );
    _description = description;
    _controller = controller;

    try {
      await controller.initialize();
    } on CameraException catch (error) {
      await _release();
      throw _unavailable(error);
    }
    if (_disposed) {
      await _release();
      return;
    }
    if (!controller.supportsImageStreaming()) {
      await _release();
      throw const SignsToSpeechUnavailable(
        'This camera cannot stream frames on this platform.',
      );
    }

    _started = true;
    _preview.value = CameraPreviewSpec(
      build: (overlay) => CameraPreview(controller, child: overlay),
      mirror: description.lensDirection == CameraLensDirection.front,
    );

    try {
      await controller.startImageStream(_onImage);
    } on CameraException catch (error) {
      _started = false;
      _preview.value = null;
      await _release();
      throw _unavailable(error);
    }
  }

  @override
  Future<void> stop() async {
    _started = false;
    _preview.value = null;

    final controller = _controller;
    if (controller == null) return;

    // `stopImageStream` throws when streaming never started, and a camera that
    // is already gone must not turn a mode switch into an exception.
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } on CameraException catch (error) {
      debugPrint('Camera image stream already gone: ${error.description}');
    }
    await _release();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await stop();
    } finally {
      try {
        await _frames.close();
      } finally {
        _preview.dispose();
      }
    }
  }

  CameraDescription _selectCamera(List<CameraDescription> cameras) {
    for (final camera in cameras) {
      if (camera.lensDirection == lensDirection) return camera;
    }
    // A device with only a rear camera still works for this mode; refusing it
    // would take the keyboard-only path on hardware that can actually capture.
    return cameras.first;
  }

  void _onImage(CameraImage image) {
    if (!_started || _disposed || _frames.isClosed) return;
    final description = _description;
    final controller = _controller;
    if (description == null || controller == null) return;

    final isFront = description.lensDirection == CameraLensDirection.front;
    final rotation = rotationForFrame(
      width: image.width,
      height: image.height,
      sensorOrientation: description.sensorOrientation,
      isFrontCamera: isFront,
      deviceOrientation: controller.value.deviceOrientation,
    );

    _frames.add(
      CapturedFrame(
        width: image.width,
        height: image.height,
        format: _pixelFormat(image.format.group),
        planes: <FramePlane>[
          for (final plane in image.planes)
            FramePlane(
              bytes: plane.bytes,
              bytesPerRow: plane.bytesPerRow,
              bytesPerPixel: plane.bytesPerPixel,
            ),
        ],
        rotation: rotation,
        isFrontCamera: isFront,
        timestampUs: DateTime.now().microsecondsSinceEpoch,
      ),
    );
  }

  static PixelFormat _pixelFormat(ImageFormatGroup group) {
    return switch (group) {
      ImageFormatGroup.yuv420 => PixelFormat.yuv420,
      ImageFormatGroup.nv21 => PixelFormat.nv21,
      ImageFormatGroup.bgra8888 => PixelFormat.bgra8888,
      _ => PixelFormat.unknown,
    };
  }

  Future<void> _release() async {
    final controller = _controller;
    _controller = null;
    _description = null;
    if (controller == null) return;
    try {
      await controller.dispose();
    } on CameraException catch (error) {
      debugPrint('Camera release failed: ${error.description}');
    }
  }

  /// Translates a plugin failure into the seam the product already understands.
  ///
  /// Permission denial and missing hardware are expected states, not bugs: the
  /// caller keeps the keyboard and shows the reason.
  static SignsToSpeechUnavailable _unavailable(CameraException error) {
    final reason = switch (error.code) {
      'CameraAccessDenied' ||
      'CameraAccessDeniedWithoutPrompt' ||
      'CameraAccessRestricted' => 'Camera permission was denied.',
      _ => 'The camera could not be opened (${error.code}).',
    };
    return SignsToSpeechUnavailable(reason);
  }
}
