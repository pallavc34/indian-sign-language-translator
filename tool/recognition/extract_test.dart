// Extracts Contract 1 features from the private corpus through the Flutter test
// harness, using the same hand_detection plugin the app runs.
//
//   SIGNS_CORPUS="$HOME/Downloads/data"
//   flutter test tool/recognition/extract_test.dart \
//       --dart-define=SIGNS_CORPUS="$SIGNS_CORPUS" \
//       --dart-define=SIGNS_OUT=/tmp/signs-v1
//
// This is the preferred extraction path: it exercises the plugin the live
// pipeline uses, so feature parity is a property of the real stack rather than
// of a look-alike. It writes only to SIGNS_OUT, never into the repository, and
// it is skipped (not passed) when SIGNS_CORPUS is absent so public CI stays
// green without the private corpus.
//
// Output layout (row = classIndex * framesPerClass + frameIndex):
//   features.f32  float32 little-endian, rows x 88
//   hands.u8      uint8 per row: number of hands written (0..2)
//   rejected.u8   uint8 per row: degenerate hands dropped by Contract 1
//   reassigned.u8 uint8 per row: hands moved into an unclaimed slot because the
//                 detector labelled both hands with the same side
//   manifest.json inventory, detector settings, and row accounting
//
// The Python adapter in extract_mediapipe.py writes the same rows and is what
// produced the shipped model on this host; see docs/models/model_card.md for
// why. Both builders must pass contract1_vectors.json before they are trusted.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hand_detection/hand_detection.dart';

import 'contract1.dart';
import 'corpus_inventory.dart';

/// Version stamped into the manifest. Changes when preprocessing or the
/// detector settings here change, so a stale output directory is detectable.
const String dartExtractorVersion =
    'hand-detection-4.3.2+contract1-conflict-reassign-v2';

const String _corpusRoot = String.fromEnvironment('SIGNS_CORPUS');
const String _outputRoot = String.fromEnvironment(
  'SIGNS_OUT',
  defaultValue: '/tmp/signs-v1',
);
const int _framesPerClass = int.fromEnvironment(
  'SIGNS_FRAMES',
  defaultValue: 1200,
);

void main() {
  test('Dart Contract 1 builder matches the Python training vectors', () {
    final fixture = jsonDecode(
      File('tool/recognition/contract1_vectors.json').readAsStringSync(),
    ) as Map<String, Object?>;
    for (final entry
        in (fixture['cases']! as List<Object?>).cast<Map<String, Object?>>()) {
      final actual = buildContract1(<HandSample>[
        for (final hand
            in (entry['hands']! as List<Object?>).cast<Map<String, Object?>>())
          HandSample(
            handedness: hand['handedness']! as String,
            score: (hand['score']! as num).toDouble(),
            xy: <double>[
              for (final value in (hand['xy']! as List<Object?>))
                (value! as num).toDouble(),
            ],
          ),
      ]);
      final expected = entry['expected']! as Map<String, Object?>;
      final expectedValues = <double>[
        for (final value in (expected['values']! as List<Object?>))
          (value! as num).toDouble(),
      ];
      expect(actual.values.length, contract1ValueCount);
      for (var index = 0; index < expectedValues.length; index++) {
        expect(
          actual.values[index],
          closeTo(expectedValues[index], 1e-6),
          reason: '${entry['name']} value[$index]',
        );
      }
      expect(actual.leftPresent, expected['left_present']);
      expect(actual.rightPresent, expected['right_present']);
      expect(actual.rejectedHands, expected['rejected_hands']);
      expect(actual.reassignedHands, expected['reassigned_hands']);
      expect(actual.duplicateHands, expected['duplicate_hands']);
    }
  });

  test('extracts Contract 1 features from the corpus', () async {
    if (_corpusRoot.isEmpty) {
      markTestSkipped(
        'SIGNS_CORPUS is not set; the private corpus is never required in CI.',
      );
      return;
    }

    final root = Directory(_corpusRoot);
    final inventory = scanCorpus(
      root: root,
      framesPerClass: _framesPerClass,
      // Hashing 281 MB is pointless here: the manifest records the digests
      // from scan.dart, and this run reads the same tree immediately after.
      hashContent: false,
    );
    expect(
      inventory.problems,
      isEmpty,
      reason: 'corpus inventory mismatch: ${inventory.problems.take(10)}',
    );

    final output = Directory(_outputRoot)..createSync(recursive: true);
    final features = BytesBuilder(copy: false);
    final hands = BytesBuilder(copy: false);
    final rejected = BytesBuilder(copy: false);
    final reassigned = BytesBuilder(copy: false);
    final perClass = <String, Map<String, int>>{};

    final detector = await HandDetector.create(
      mode: HandMode.boxesAndLandmarks,
      landmarkModel: HandLandmarkModel.full,
      // The 2026-11-27 audit found a hand in essentially every frame at these
      // thresholds; keeping them matching the offline adapter avoids the two
      // paths disagreeing on near-miss detections.
      detectorConf: 0.15,
      minLandmarkScore: 0.15,
      maxDetections: 2,
      // Each still is independent. Tracking across unrelated frames would
      // let a previous class influence the next one.
      enableTracking: false,
    );

    final started = DateTime.now();
    try {
      for (
        var classIndex = 0;
        classIndex < canonicalLabels.length;
        classIndex++
      ) {
        final label = canonicalLabels[classIndex];
        var misses = 0;
        var twoHands = 0;
        var rejections = 0;
        var reassignments = 0;
        var unlabelled = 0;

        for (var frame = 0; frame < _framesPerClass; frame++) {
          final bytes = File('${root.path}/$label/$frame.jpg')
              .readAsBytesSync();
          final detected = await detector.detect(bytes);

          final samples = <HandSample>[];
          for (final hand in detected) {
            if (!hand.hasLandmarks ||
                hand.landmarks.length != contract1LandmarkCount) {
              continue;
            }
            final handedness = hand.handedness;
            if (handedness == null) {
              unlabelled++;
              continue;
            }
            samples.add(
              HandSample(
                handedness: handedness == Handedness.left
                    ? leftHandLabel
                    : rightHandLabel,
                // The plugin exposes the detector score, not the handedness
                // classifier's; it is only a duplicate-label tie-break here.
                score: hand.score,
                xy: <double>[
                  for (final landmark in hand.landmarks) ...[
                    landmark.x,
                    landmark.y,
                  ],
                ],
              ),
            );
          }

          final sample = buildContract1(samples);
          features.add(
            Uint8List.view(
              sample.values.buffer,
              sample.values.offsetInBytes,
              sample.values.lengthInBytes,
            ),
          );
          final presentCount =
              (sample.leftPresent ? 1 : 0) + (sample.rightPresent ? 1 : 0);
          hands.addByte(presentCount);
          rejected.addByte(sample.rejectedHands);
          reassigned.addByte(sample.reassignedHands);
          if (presentCount == 0) {
            misses++;
          }
          if (presentCount == 2) {
            twoHands++;
          }
          rejections += sample.rejectedHands;
          reassignments += sample.reassignedHands;
        }

        perClass[label] = <String, int>{
          'detector_misses': misses,
          'two_hand_frames': twoHands,
          'degenerate_hands': rejections,
          'reassigned_hands': reassignments,
          'unlabelled_hands': unlabelled,
        };
        // ignore: avoid_print
        print('[extract-dart] $label done (${perClass.length}/35)');
      }
    } finally {
      await detector.dispose();
    }

    File('${output.path}/features.f32').writeAsBytesSync(features.takeBytes());
    File('${output.path}/hands.u8').writeAsBytesSync(hands.takeBytes());
    File('${output.path}/rejected.u8').writeAsBytesSync(rejected.takeBytes());
    File('${output.path}/reassigned.u8')
        .writeAsBytesSync(reassigned.takeBytes());

    final manifest = <String, Object?>{
      'schema': 1,
      'extractor_version': dartExtractorVersion,
      'created_utc': DateTime.now().toUtc().toIso8601String(),
      'labels': canonicalLabels,
      'frames_per_class': _framesPerClass,
      'row_order': 'class_index major, frame index minor',
      'split': <String, List<int>>{
        'train': <int>[0, 799],
        'gap_1': <int>[800, 849],
        'validation': <int>[850, 999],
        'gap_2': <int>[1000, 1049],
        'test': <int>[1050, 1199],
      },
      'detector': <String, Object?>{
        'package': 'hand_detection 4.3.2',
        'coordinates': 'original image pixels (isotropic)',
        'landmark_model': 'full',
        'min_detection_confidence': 0.15,
        'min_landmark_score': 0.15,
        'max_hands': 2,
        'tracking': false,
      },
      'corpus': <String, Object?>{
        'digest': inventory.inventoryDigest,
        'frames': inventory.totalFrames,
        'bytes': inventory.totalBytes,
      },
      'per_class': perClass,
      'elapsed_seconds':
          DateTime.now().difference(started).inMilliseconds / 1000,
    };
    File(
      '${output.path}/manifest.json',
    ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(manifest));

    // A run that silently extracted nothing would otherwise look successful.
    final featureBytes = File('${output.path}/features.f32').lengthSync();
    expect(
      featureBytes,
      canonicalLabels.length * _framesPerClass * contract1ValueCount * 4,
    );
  }, timeout: const Timeout(Duration(hours: 6)));
}
