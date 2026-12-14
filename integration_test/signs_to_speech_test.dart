import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';
import 'package:sign_language_translator/features/signs_to_speech/ui/camera_signs_panel.dart';
import 'package:sign_language_translator/screens/MainScaffold.dart';
import 'package:sign_language_translator/screens/SignsToSpeechTranslator.dart';

import '../test/signs_to_speech/support/support.dart';

/// Real-UI, fake-sensing lane for the signs-to-speech mode.
///
/// This runs on a phone or emulator without camera hardware: the production
/// screen, transcript card, camera panel, latch, controller, and mode shell are
/// real, while [FakeLandmarkSource], [FakeRecognizer], and [FakeTts] replace the
/// three ports. That is the point of the test — the device lane must prove the
/// transport and product wiring, not the camera or the corpus, so it needs
/// neither `~/Downloads/data` nor a real `signs_to_speech_v1.tflite`.
///
/// Dwell and release decisions are driven by frame timestamps, not wall-clock
/// timers, so emitting frames one pump apart is deterministic on device.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // 50 ms per frame is 20 fps, above the plan's 15 fps floor, and makes the
  // 300 ms dwell and 250 ms release land on exact frame counts.
  const int frameStepUs = 50000;

  const RecognitionResult acceptedL = RecognitionResult(
    'L',
    0.94,
    true,
    'integration-fake-v1',
  );
  const RecognitionResult rejectedL = RecognitionResult(
    'L',
    0.35,
    false,
    'integration-fake-v1',
  );

  Future<void> pumpMode(
    WidgetTester tester, {
    required FakeLandmarkSource source,
    required FakeRecognizer recognizer,
    required FakeTts tts,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MainScaffold(
          initialMode: AppMode.signsToSpeech,
          signsToSpeechBuilder: (context) => SignsToSpeechTranslator(
            landmarkSource: source,
            recognizer: recognizer,
            tts: tts,
            enableCamera: true,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  String transcript(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  /// Emits [count] present-hand frames starting at [startUs] and returns the
  /// timestamp of the next frame.
  Future<int> emitHeldSign(
    WidgetTester tester,
    FakeLandmarkSource source, {
    required int startUs,
    required int count,
  }) async {
    var timestampUs = startUs;
    for (var index = 0; index < count; index++) {
      source.emit(syntheticLandmarkFrame(timestampUs: timestampUs));
      await tester.pump();
      timestampUs += frameStepUs;
    }
    return timestampUs;
  }

  /// Emits frames with no hand, which is the release path the plan requires
  /// (hand absence for 250 ms, or confidence below threshold).
  Future<int> emitHandAbsent(
    WidgetTester tester,
    FakeLandmarkSource source, {
    required int startUs,
    required int count,
  }) async {
    var timestampUs = startUs;
    for (var index = 0; index < count; index++) {
      source.emit(
        syntheticLandmarkFrame(
          timestampUs: timestampUs,
          leftPresent: false,
          rightPresent: false,
        ),
      );
      await tester.pump();
      timestampUs += frameStepUs;
    }
    return timestampUs;
  }

  Future<void> settleCamera(WidgetTester tester) async {
    // start() loads the classifier, subscribes, then starts the source; each is
    // an awaited fake future, so a couple of pumps flush the whole chain.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
  }

  testWidgets('camera commits one L per hold, shows rejection, and re-speaks', (
    tester,
  ) async {
    final source = FakeLandmarkSource();
    // Exactly one classification per present-hand frame: seven frames for the
    // first dwell, ten held frames that must not append, seven for the second
    // dwell, then one rejected frame. Absent-hand frames are rejected before
    // classification, so they consume no queued result.
    final recognizer = FakeRecognizer(
      results: <RecognitionResult>[
        ...List<RecognitionResult>.filled(24, acceptedL),
        rejectedL,
      ],
    );
    final tts = FakeTts();

    await pumpMode(tester, source: source, recognizer: recognizer, tts: tts);

    // Mounting the camera mode must never start capture on its own.
    expect(source.startCalls, 0);
    expect(recognizer.loadCalls, 0);
    expect(transcript(tester), isEmpty);
    expect(find.text('Tap signs to build words...'), findsOneWidget);

    await tester.tap(find.text('Camera'));
    await settleCamera(tester);

    expect(recognizer.loadCalls, 1);
    expect(source.startCalls, 1);
    expect(source.hasListener, isTrue);
    expect(
      find.text('Camera running. Hold a sign steady for a moment.'),
      findsOneWidget,
    );

    // One dwell of L (300 ms at 50 ms per frame) appends exactly one letter.
    var timestampUs = await emitHeldSign(tester, source, startUs: 0, count: 6);
    expect(transcript(tester), isEmpty, reason: 'dwell must finish first');

    timestampUs = await emitHeldSign(
      tester,
      source,
      startUs: timestampUs,
      count: 1,
    );
    expect(transcript(tester), 'L');

    // Keeping L held must not append a second L: the latch rule the plan
    // calls out for a long "L".
    timestampUs = await emitHeldSign(
      tester,
      source,
      startUs: timestampUs,
      count: 10,
    );
    expect(transcript(tester), 'L', reason: 'a held sign commits once');

    // Release the latch with 300 ms of hand absence, then hold L again.
    timestampUs = await emitHandAbsent(
      tester,
      source,
      startUs: timestampUs,
      count: 6,
    );
    expect(transcript(tester), 'L');

    timestampUs = await emitHeldSign(
      tester,
      source,
      startUs: timestampUs,
      count: 7,
    );
    expect(
      transcript(tester),
      'LL',
      reason: 'a released label must be able to commit again',
    );

    // A rejected classification is visible and never appended. The live status
    // sits at the top of the camera panel, so assert it directly. The rejection
    // banner is further down the panel's lazy list, so scroll it into view the
    // way a user would instead of depending on the device's screen height.
    source.emit(syntheticLandmarkFrame(timestampUs: timestampUs));
    await tester.pump();
    expect(transcript(tester), 'LL');
    expect(find.text('Uncertain: L'), findsOneWidget);
    expect(find.text('Confidence 35%'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Hold the sign steady.'),
      120,
      scrollable: find.descendant(
        of: find.byType(CameraSignsPanel),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.textContaining('Hold the sign steady.'), findsOneWidget);

    // Speak the transcript, edit it, and speak the edit. FakeTts records the
    // commands so an interrupted or skipped re-speak fails here.
    await tester.tap(find.widgetWithText(FilledButton, 'Speak'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tts.spoken, <String>['LL']);
    expect(tts.availabilityChecks, 1);

    await tester.tap(find.byTooltip('Backspace'));
    await tester.pump();
    expect(transcript(tester), 'L');

    await tester.tap(find.widgetWithText(FilledButton, 'Speak'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tts.spoken, <String>['LL', 'L']);
    expect(tts.availabilityChecks, 2);
  });

  testWidgets('a denied camera is visible and the keyboard stays usable', (
    tester,
  ) async {
    final source = FakeLandmarkSource(
      startError: const SignsToSpeechUnavailable(
        'Camera permission was denied.',
      ),
    );
    final recognizer = FakeRecognizer();
    final tts = FakeTts();

    await pumpMode(tester, source: source, recognizer: recognizer, tts: tts);

    await tester.tap(find.text('Camera'));
    await settleCamera(tester);

    // The failure reaches the user twice on purpose: once as the camera panel's
    // status and once as the error row under the transcript. Either is enough
    // for this lane, so assert presence rather than an exact count.
    expect(find.textContaining('Camera permission was denied.'), findsWidgets);
    expect(transcript(tester), isEmpty);

    // The keyboard is the documented fallback and must keep working after the
    // denial, without needing the camera to come back. Tile A is the first grid
    // cell; its badge is the only 'A' on the keyboard surface, and tapping it
    // goes through the tile's InkWell exactly like a user tap.
    await tester.tap(find.text('Keyboard'));
    await tester.pump();
    await tester.tap(find.text('A'));
    await tester.pump();
    expect(transcript(tester), 'a');
  });
}
