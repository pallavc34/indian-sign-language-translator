import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';

import '../support/support.dart';

void main() {
  group('label order', () {
    test('is A-Z followed by 1-9, with no 0 and no duplicates', () {
      final alphabet = List<String>.generate(
        26,
        (index) => String.fromCharCode(65 + index),
      );

      expect(signsToSpeechLabels, hasLength(35));
      expect(signsToSpeechLabels.toSet(), hasLength(35));
      expect(signsToSpeechLabels.sublist(0, 26), alphabet);
      expect(signsToSpeechLabels.sublist(26), <String>[
        '1',
        '2',
        '3',
        '4',
        '5',
        '6',
        '7',
        '8',
        '9',
      ]);
      expect(signsToSpeechLabels, isNot(contains('0')));
      expect(signsToSpeechModelOutputCount, signsToSpeechLabels.length);
    });

    test('model asset is the pinned v1 path', () {
      expect(
        signsToSpeechModelAsset,
        'assets/models/signs_to_speech_v1.tflite',
      );
    });
  });

  group('LandmarkFrame', () {
    test('declares schema version 1 and an 88-value vector', () {
      expect(LandmarkFrame.schemaVersion, 1);
      expect(LandmarkFrame.valueCount, 88);
    });

    test('canonical frame reports a canonical shape', () {
      final frame = canonicalSyntheticFrame();

      expect(frame.hasCanonicalShape, isTrue);
      expect(frame.values, hasLength(LandmarkFrame.valueCount));
      expect(frame.leftPresent, isTrue);
      expect(frame.rightPresent, isTrue);
      expect(frame.timestampUs, 0);
      expect(frame.extractorVersion, canonicalExtractorVersion);
    });

    test('wrong-length values are reported, not repaired', () {
      final frame = LandmarkFrame(
        values: Float32List(87),
        leftPresent: false,
        rightPresent: false,
        timestampUs: 0,
        extractorVersion: 'test',
      );

      expect(frame.hasCanonicalShape, isFalse);
      expect(frame.values, hasLength(87));
    });
  });

  group('PoseWindow', () {
    test('keeps frames in capture order', () {
      final first = syntheticLandmarkFrame(timestampUs: 100);
      final second = syntheticLandmarkFrame(timestampUs: 200);
      final window = PoseWindow(<LandmarkFrame>[first, second]);

      expect(window.frames, hasLength(2));
      expect(window.frames[0].timestampUs, 100);
      expect(window.frames[1].timestampUs, 200);
      expect(window.frames[0], same(first));
    });

    test('allows an empty window at the seam', () {
      expect(const PoseWindow(<LandmarkFrame>[]).frames, isEmpty);
    });
  });

  group('RecognitionResult', () {
    test('preserves every field, including rejection', () {
      const result = RecognitionResult('Q', 0.42, false, 'v1-test');

      expect(result.label, 'Q');
      expect(result.confidence, 0.42);
      expect(result.accepted, isFalse);
      expect(result.modelVersion, 'v1-test');
    });
  });
}
