import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';
import 'package:sign_language_translator/features/signs_to_speech/data/transcript_controller.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/recognition_engine.dart';
import 'package:sign_language_translator/features/signs_to_speech/ui/signs_to_speech_screen.dart';
import 'package:sign_language_translator/features/signs_to_speech/ui/transcript_card.dart';
import 'package:sign_language_translator/screens/SignsToSpeechTranslator.dart';

import '../support/support.dart';

void main() {
  late FakeLandmarkSource source;
  late FakeRecognizer recognizer;
  late FakeTts tts;
  late SignsToSpeechController controller;

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpScreen(
    WidgetTester tester, {
    bool showCameraControls = false,
  }) async {
    source = FakeLandmarkSource();
    recognizer = FakeRecognizer();
    tts = FakeTts(available: false);
    controller = SignsToSpeechController(
      engine: RecognitionEngine(source: source, recognizer: recognizer),
      tts: tts,
      haptic: () async {},
    );
    usePhoneViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SignsToSpeechScreen(
          controller: controller,
          showSurfaceSwitch: showCameraControls,
        ),
      ),
    );
    await tester.pump();
  }

  final letterA = find.byWidgetPredicate(
    (widget) =>
        widget is Image && widget.image == const AssetImage('images/a.png'),
  );

  testWidgets('keyboard is the default and edits the shared transcript', (
    tester,
  ) async {
    await pumpScreen(tester);

    expect(find.text(transcriptPlaceholder), findsOneWidget);

    await tester.tap(letterA);
    await tester.pump();
    expect(find.text('a'), findsOneWidget);

    await tester.tap(find.byTooltip('Backspace'));
    await tester.pump();
    expect(find.text(transcriptPlaceholder), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('camera surface states the A-Z and 1-9 scope', (tester) async {
    await pumpScreen(tester, showCameraControls: true);

    await tester.tap(find.byIcon(Icons.camera_alt));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('A–Z and 1–9'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.keyboard));
    await tester.pumpAndSettle();
    expect(letterA, findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('speaking without an offline voice shows the download hint', (
    tester,
  ) async {
    await pumpScreen(tester);

    controller.setText('HELLO');
    await tester.pump();

    await tester.tap(find.text('Speak'));
    await tester.pumpAndSettle();

    expect(find.textContaining('offline English voice'), findsOneWidget);
    expect(tts.spoken, isEmpty);
    expect(controller.hasSpoken, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a rejected classification stays visible in camera mode', (
    tester,
  ) async {
    recognizer = FakeRecognizer(
      results: const <RecognitionResult>[
        RecognitionResult('L', 0.2, false, 'fake-v1'),
      ],
    );
    source = FakeLandmarkSource();
    tts = FakeTts();
    controller = SignsToSpeechController(
      engine: RecognitionEngine(source: source, recognizer: recognizer),
      tts: tts,
      haptic: () async {},
    );
    usePhoneViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SignsToSpeechScreen(
          controller: controller,
          showSurfaceSwitch: true,
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byIcon(Icons.camera_alt));
    await tester.pumpAndSettle();

    source.emit(syntheticLandmarkFrame(timestampUs: 0));
    await tester.pumpAndSettle();

    expect(find.textContaining('Uncertain'), findsWidgets);
    expect(controller.text, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the translator seam still hosts the original keyboard', (
    tester,
  ) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: SignsToSpeechTranslator()));
    await tester.pump();

    expect(find.text(transcriptPlaceholder), findsOneWidget);
    await tester.tap(letterA);
    await tester.pump();
    expect(find.text('a'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
