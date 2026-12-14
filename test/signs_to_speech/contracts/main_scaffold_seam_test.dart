import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sign_language_translator/screens/MainScaffold.dart';
import 'package:sign_language_translator/widgets/ModeSwitch.dart';

void main() {
  // Same viewport as the existing switch regression test so both exercise the
  // phone layout.
  Future<void> pumpScaffold(WidgetTester tester, Widget scaffold) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: scaffold));
    await tester.pump();
  }

  testWidgets('initialMode opens signs-to-speech with the switch intact', (
    tester,
  ) async {
    await pumpScaffold(
      tester,
      const MainScaffold(initialMode: AppMode.signsToSpeech),
    );

    expect(find.text('Tap signs to build words...'), findsOneWidget);
    expect(find.byType(ModeSwitch), findsOneWidget);

    await tester.tap(find.byType(ModeSwitch));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Say or type a word'), findsOneWidget);
  });

  testWidgets('signsToSpeechBuilder can host a future camera screen', (
    tester,
  ) async {
    await pumpScaffold(
      tester,
      MainScaffold(
        signsToSpeechBuilder: (context) =>
            const Center(child: Text('camera host seam')),
      ),
    );

    // The default mode is still speech-to-signs, so the injected host is not
    // visible until the switch is used.
    expect(find.text('Say or type a word'), findsOneWidget);

    await tester.tap(find.byType(ModeSwitch));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('camera host seam'), findsOneWidget);
    expect(find.text('Tap signs to build words...'), findsNothing);
  });
}
