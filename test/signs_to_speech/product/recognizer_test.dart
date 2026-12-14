import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/contracts.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/behaviour.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/reject_gate.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/sign_logits_model.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/signs_recognizer.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/softmax.dart';

import '../support/support.dart';

final class RecordingLogitsModel implements SignLogitsModel {
  RecordingLogitsModel(this._logits);

  final Float32List _logits;
  Float32List? lastInput;
  int loadCalls = 0;
  int disposeCalls = 0;

  @override
  String get modelVersion => 'test-model-v1';

  @override
  Future<void> load() async {
    loadCalls++;
  }

  @override
  Future<Float32List> logits(Float32List input) async {
    lastInput = Float32List.fromList(input);
    return Float32List.fromList(_logits);
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

Float32List logitsFor(int index, {double peak = 10}) {
  final logits = Float32List(signsToSpeechModelOutputCount);
  logits[index] = peak;
  return logits;
}

void main() {
  group('softmax', () {
    test('normalises logits into a probability distribution', () {
      final probabilities = softmaxLogits(
        Float32List.fromList(<double>[1, 2, 3]),
      );
      expect(probabilities, hasLength(3));
      expect(probabilities.reduce((a, b) => a + b), closeTo(1.0, 1e-6));
      expect(probabilities[2], greaterThan(probabilities[1]));
      expect(probabilities[1], greaterThan(probabilities[0]));
    });

    test('is stable for large logits', () {
      final probabilities = softmaxLogits(
        Float32List.fromList(<double>[1000, 1001, 999]),
      );
      for (final probability in probabilities) {
        expect(probability.isFinite, isTrue);
      }
      expect(probabilities.reduce((a, b) => a + b), closeTo(1.0, 1e-6));
    });

    test('non-finite logits yield zeros instead of NaN probabilities', () {
      final probabilities = softmaxLogits(
        Float32List.fromList(<double>[double.nan, 1, 2]),
      );
      expect(probabilities.every((value) => value == 0), isTrue);
    });

    test('argmax resolves ties to the earliest index', () {
      expect(argmax(Float32List.fromList(<double>[0.1, 0.4, 0.4, 0.1])), 1);
    });

    test('argmax rejects an empty input', () {
      expect(() => argmax(Float32List(0)), throwsArgumentError);
    });
  });

  group('reject gate', () {
    const gate = RejectionGate();

    test('accepts the canonical frame window', () {
      final window = PoseWindow(<LandmarkFrame>[canonicalSyntheticFrame()]);
      expect(gate.qualityProblem(window), isNull);
      expect(gate.accepts(0.8), isTrue);
      expect(gate.accepts(0.799), isFalse);
    });

    test('rejects an empty window', () {
      expect(
        gate.qualityProblem(const PoseWindow(<LandmarkFrame>[])),
        RejectionReason.emptyWindow,
      );
    });

    test('rejects a frame without the canonical 88-value shape', () {
      final frame = LandmarkFrame(
        values: Float32List(LandmarkFrame.valueCount - 1),
        leftPresent: true,
        rightPresent: false,
        timestampUs: 0,
        extractorVersion: 'test',
      );
      expect(
        gate.qualityProblem(PoseWindow(<LandmarkFrame>[frame])),
        RejectionReason.malformedFrame,
      );
    });

    test('rejects a window with no hand', () {
      final frame = syntheticLandmarkFrame(
        leftPresent: false,
        rightPresent: false,
      );
      expect(
        gate.qualityProblem(PoseWindow(<LandmarkFrame>[frame])),
        RejectionReason.noHand,
      );
    });

    test('rejects non-finite landmark values', () {
      final values = syntheticLandmarkValues();
      values[3] = double.infinity;
      final frame = LandmarkFrame(
        values: values,
        leftPresent: true,
        rightPresent: true,
        timestampUs: 0,
        extractorVersion: 'test',
      );
      expect(
        gate.qualityProblem(PoseWindow(<LandmarkFrame>[frame])),
        RejectionReason.nonFiniteValue,
      );
    });

    test('rejects a non-finite confidence', () {
      expect(gate.accepts(double.nan), isFalse);
    });
  });

  group('signs recognizer', () {
    test('classify requires load', () async {
      final recognizer = SignsRecognizer(
        model: RecordingLogitsModel(logitsFor(0)),
      );
      await expectLater(
        recognizer.classify(
          PoseWindow(<LandmarkFrame>[canonicalSyntheticFrame()]),
        ),
        throwsStateError,
      );
    });

    test('averages the window and returns the argmax label', () async {
      final model = RecordingLogitsModel(logitsFor(11)); // L
      final recognizer = SignsRecognizer(model: model);
      await recognizer.load();

      final frameA = syntheticLandmarkFrame(timestampUs: 0);
      final frameB = syntheticLandmarkFrame(timestampUs: 100000);
      final result = await recognizer.classify(
        PoseWindow(<LandmarkFrame>[frameA, frameB]),
      );

      expect(result.label, 'L');
      expect(result.accepted, isTrue);
      // One logit at 10 against 34 zeros is a sharp but finite softmax:
      // exp(10) / (exp(10) + 34), not exactly 1.
      final expectedConfidence =
          math.exp(10) / (math.exp(10) + signsToSpeechModelOutputCount - 1);
      expect(result.confidence, closeTo(expectedConfidence, 1e-6));
      expect(result.modelVersion, 'test-model-v1');
      expect(model.loadCalls, 1);
      expect(model.lastInput, isNotNull);
      expect(model.lastInput, hasLength(LandmarkFrame.valueCount));
      // Averaging two identical frames reproduces the canonical sample.
      expect(model.lastInput![0], canonicalSyntheticValues()[0]);
      expect(model.lastInput![84], 1);
      expect(model.lastInput![85], 1);
    });

    test('low confidence is rejected without inventing a class', () async {
      final model = RecordingLogitsModel(
        Float32List(signsToSpeechModelOutputCount),
      );
      final recognizer = SignsRecognizer(model: model);
      await recognizer.load();

      final result = await recognizer.classify(
        PoseWindow(<LandmarkFrame>[canonicalSyntheticFrame()]),
      );

      expect(result.accepted, isFalse);
      expect(result.label, 'A'); // argmax of a uniform distribution
      expect(result.confidence, lessThan(signsToSpeechMinConfidence));
    });

    test('a malformed window is rejected before inference', () async {
      final model = RecordingLogitsModel(logitsFor(0));
      final recognizer = SignsRecognizer(model: model);
      await recognizer.load();

      final result = await recognizer.classify(
        const PoseWindow(<LandmarkFrame>[]),
      );

      expect(result.accepted, isFalse);
      expect(result.label, isEmpty);
      expect(model.lastInput, isNull);
    });

    group('window averaging', () {
      test('averages coordinates over frames where the hand is present', () {
        final valuesA = Float32List(LandmarkFrame.valueCount);
        valuesA[0] = 2;
        valuesA[1] = 4;
        valuesA[84] = 1;
        final valuesB = Float32List(LandmarkFrame.valueCount);
        valuesB[0] = 4;
        valuesB[1] = 8;
        valuesB[84] = 1;

        final averaged = averagePoseWindow(
          PoseWindow(<LandmarkFrame>[
            LandmarkFrame(
              values: valuesA,
              leftPresent: true,
              rightPresent: false,
              timestampUs: 0,
              extractorVersion: 'test',
            ),
            LandmarkFrame(
              values: valuesB,
              leftPresent: true,
              rightPresent: false,
              timestampUs: 100000,
              extractorVersion: 'test',
            ),
          ]),
        );

        expect(averaged[0], 3);
        expect(averaged[1], 6);
        expect(averaged[84], 1);
        expect(averaged[85], 0);
        expect(averaged[42], 0);
        expect(averaged[86], 0);
        expect(averaged[87], 0);
      });

      test('averages the wrist delta only when both hands are present', () {
        final averaged = averagePoseWindow(
          PoseWindow(<LandmarkFrame>[
            syntheticLandmarkFrame(
              leftPresent: true,
              rightPresent: false,
              timestampUs: 0,
            ),
            syntheticLandmarkFrame(
              leftPresent: true,
              rightPresent: true,
              wristDx: 0.5,
              wristDy: 0.25,
              timestampUs: 100000,
            ),
            syntheticLandmarkFrame(
              leftPresent: true,
              rightPresent: true,
              wristDx: 0.7,
              wristDy: 0.35,
              timestampUs: 200000,
            ),
          ]),
        );

        expect(averaged[86], closeTo(0.6, 1e-6));
        expect(averaged[87], closeTo(0.3, 1e-6));
      });

      test('an empty window averages to zeros', () {
        final averaged = averagePoseWindow(const PoseWindow(<LandmarkFrame>[]));
        expect(averaged, hasLength(LandmarkFrame.valueCount));
        for (final value in averaged) {
          expect(value, 0);
        }
      });
    });
  });
}
