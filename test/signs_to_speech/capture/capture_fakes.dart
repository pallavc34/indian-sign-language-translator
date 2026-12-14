import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/captured_frame.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/frame_source.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/hand_observation.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/landmark_extractor.dart';

/// [FrameSource] that never touches a camera.
///
/// The controller is a synchronous broadcast, so a test can emit a frame and
/// assert in the same turn the way the real camera callback behaves.
final class FakeFrameSource implements FrameSource {
  final StreamController<CapturedFrame> controller =
      StreamController<CapturedFrame>.broadcast(sync: true);
  final ValueNotifier<CameraPreviewSpec?> previewNotifier =
      ValueNotifier<CameraPreviewSpec?>(null);

  int startCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;

  /// Thrown from [start] when set, mirroring a denied permission or missing
  /// camera.
  Object? startError;

  /// Runs inside [start] before it returns, used to prove the pipeline
  /// subscribes before the source can deliver a frame.
  void Function()? onStart;

  @override
  Stream<CapturedFrame> get frames => controller.stream;

  @override
  ValueListenable<CameraPreviewSpec?> get preview => previewNotifier;

  @override
  Future<void> start() async {
    startCalls++;
    onStart?.call();
    final error = startError;
    if (error != null) throw error;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await close();
    previewNotifier.dispose();
  }

  void emit(CapturedFrame frame) {
    if (controller.isClosed) return;
    controller.add(frame);
  }

  /// Closes the controller without counting as a dispose, for teardown after a
  /// test already disposed the source.
  Future<void> close() async {
    if (!controller.isClosed) await controller.close();
  }
}

/// [LandmarkExtractor] with scripted answers and a controllable gate.
final class FakeExtractor implements LandmarkExtractor {
  final List<CapturedFrame> frames = <CapturedFrame>[];

  /// Answers in order. A [HandExtraction] is returned; anything else is thrown.
  /// When empty the extractor returns [HandExtraction.empty].
  final List<Object> outcomes = <Object>[];

  /// Blocks every extraction until completed, so a test can hold one frame in
  /// flight and check that newer frames are dropped rather than queued.
  Completer<void>? gate;

  int resetTrackingCalls = 0;
  int disposeCalls = 0;

  @override
  Future<HandExtraction> extract(CapturedFrame frame) async {
    frames.add(frame);
    final pending = gate;
    if (pending != null && !pending.isCompleted) await pending.future;
    if (outcomes.isEmpty) return HandExtraction.empty;
    final outcome = outcomes.removeAt(0);
    if (outcome is HandExtraction) return outcome;
    throw outcome;
  }

  @override
  Future<void> resetTracking() async {
    resetTrackingCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}
