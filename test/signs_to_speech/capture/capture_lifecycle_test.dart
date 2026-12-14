import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/camera_landmark_preview.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/camera_landmark_source.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/capture_lifecycle.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/captured_frame.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/frame_source.dart';
import 'package:sign_language_translator/features/signs_to_speech/capture/hand_landmark_overlay.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/hand_observation.dart';

import 'capture_fakes.dart';
import 'hand_fixtures.dart';

void main() {
  /// Delivers a lifecycle change the way the engine does.
  ///
  /// Going through the channel exercises the real transition logic (resumed to
  /// paused passes through inactive and hidden) instead of poking a protected
  /// binding method from a test.
  Future<void> setLifecycleState(
    WidgetTester tester,
    AppLifecycleState state,
  ) async {
    unawaited(
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.lifecycle.name,
        const StringCodec().encodeMessage(state.toString()),
        (_) {},
      ),
    );
    // Two pumps: one drains the microtask that the stop() chain continues on,
    // the next rebuilds anything listening to the source.
    await tester.pump();
    await tester.pump();
  }

  CapturedFrame capturedFrame() {
    return const CapturedFrame(
      width: 640,
      height: 480,
      planes: <FramePlane>[],
      format: PixelFormat.yuv420,
      rotation: null,
      isFrontCamera: true,
      timestampUs: 0,
    );
  }

  group('CaptureLifecycleScope', () {
    testWidgets('stops capture when the app is paused', (tester) async {
      final frameSource = FakeFrameSource();
      final source = CameraLandmarkSource(
        frameSource: frameSource,
        extractor: FakeExtractor(),
      );
      await source.start();
      expect(source.isRunning, isTrue);

      await tester.pumpWidget(
        CaptureLifecycleScope(source: source, child: const SizedBox()),
      );

      await setLifecycleState(tester, AppLifecycleState.paused);

      expect(source.isRunning, isFalse);
      expect(frameSource.stopCalls, 1);

      await source.dispose();
      await frameSource.close();
    });

    testWidgets('stops capture when the app is hidden', (tester) async {
      final frameSource = FakeFrameSource();
      final source = CameraLandmarkSource(
        frameSource: frameSource,
        extractor: FakeExtractor(),
      );
      await source.start();

      await tester.pumpWidget(
        CaptureLifecycleScope(source: source, child: const SizedBox()),
      );

      await setLifecycleState(tester, AppLifecycleState.hidden);

      expect(source.isRunning, isFalse);

      await source.dispose();
      await frameSource.close();
    });

    testWidgets('does not start capture on mount or on resume', (tester) async {
      final frameSource = FakeFrameSource();
      final source = CameraLandmarkSource(
        frameSource: frameSource,
        extractor: FakeExtractor(),
      );

      await tester.pumpWidget(
        CaptureLifecycleScope(source: source, child: const SizedBox()),
      );
      await setLifecycleState(tester, AppLifecycleState.resumed);

      expect(frameSource.startCalls, 0);
      expect(source.isRunning, isFalse);

      await source.dispose();
      await frameSource.close();
    });
  });

  group('CameraLandmarkPreview', () {
    testWidgets('never opens the camera merely by being mounted', (
      tester,
    ) async {
      final frameSource = FakeFrameSource();
      final source = CameraLandmarkSource(
        frameSource: frameSource,
        extractor: FakeExtractor(),
      );

      await tester.pumpWidget(CameraLandmarkPreview(source: source));
      await tester.pump();

      expect(frameSource.startCalls, 0);
      expect(source.isRunning, isFalse);

      await source.dispose();
      await frameSource.close();
    });

    testWidgets('paints the landmark overlay once frames arrive', (
      tester,
    ) async {
      final frameSource = FakeFrameSource();
      final extractor = FakeExtractor()
        ..outcomes.add(
          HandExtraction(
            hands: <HandObservation>[handFixtureObservation()],
            imageWidth: 640,
            imageHeight: 480,
          ),
        );
      final source = CameraLandmarkSource(
        frameSource: frameSource,
        extractor: extractor,
      );
      frameSource.previewNotifier.value = CameraPreviewSpec(
        build: (overlay) => SizedBox.expand(child: overlay),
        mirror: true,
      );

      await tester.pumpWidget(CameraLandmarkPreview(source: source));
      await source.start();
      frameSource.emit(capturedFrame());
      await tester.pump();
      await tester.pump();

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.painter is HandLandmarkOverlayPainter,
        ),
        findsOneWidget,
      );

      await source.dispose();
      await frameSource.close();
    });
  });
}
