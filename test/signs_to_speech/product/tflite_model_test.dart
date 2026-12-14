import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/tflite_sign_logits_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a missing model asset becomes an unavailable state', () async {
    final model = TfliteSignLogitsModel(
      assetPath: 'assets/models/__missing_signs_model__.tflite',
    );
    addTearDown(model.dispose);

    await expectLater(model.load(), throwsA(isA<SignsToSpeechUnavailable>()));
  });

  test('an unloaded model refuses to run inference', () async {
    final model = TfliteSignLogitsModel(
      assetPath: 'assets/models/__missing_signs_model__.tflite',
    );
    addTearDown(model.dispose);

    await expectLater(
      model.logits(Float32List(LandmarkFrame.valueCount)),
      throwsA(isA<SignsToSpeechUnavailable>()),
    );
  });
}
