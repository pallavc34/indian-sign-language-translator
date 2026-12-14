// Verifies the shipped TFLite asset against the committed parity fixture.
//
//   flutter test tool/recognition/parity_test.dart \
//       --dart-define=SIGNS_MODEL=assets/models/signs_to_speech_v1.tflite
//
// The fixture records, for each input, the logits the model produced on the
// host when the model was exported. This test runs the same asset through the
// Dart LiteRT runtime the app uses, so a toolchain, quantisation, or export
// drift shows up as a failed gate rather than as a silently different model.
//
// It needs no corpus, camera, or network. It does need the native asset hook to
// build, which is why this is a `flutter test` rather than a `dart run`.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_litert/flutter_litert.dart';
import 'package:flutter_test/flutter_test.dart';

const String _modelPath = String.fromEnvironment(
  'SIGNS_MODEL',
  defaultValue: 'assets/models/signs_to_speech_v1.tflite',
);

/// Plan budget for all model assets, not just this one.
const int _modelBudgetBytes = 12 * 1000 * 1000;

void main() {
  // `flutter test` runs with the package root as the working directory and
  // points Platform.script at the test shell, so resolve the fixture from the
  // working directory first and fall back to the script location.
  final fixtureFile = File('tool/recognition/parity_vectors.json').existsSync()
      ? File('tool/recognition/parity_vectors.json')
      : File(Platform.script.resolve('parity_vectors.json').toFilePath());

  test('parity fixture exists and matches the model on disk', () {
    expect(
      fixtureFile.existsSync(),
      isTrue,
      reason: 'missing ${fixtureFile.path}; run make_parity_vectors.py',
    );
    final fixture =
        jsonDecode(fixtureFile.readAsStringSync()) as Map<String, Object?>;
    final model = File(_modelPath);
    expect(model.existsSync(), isTrue, reason: 'missing model $_modelPath');
    expect(
      model.lengthSync(),
      lessThanOrEqualTo(_modelBudgetBytes),
      reason: 'model alone exceeds the plan budget',
    );
    expect(fixture['model_bytes'], model.lengthSync());

    // A model rebuilt without regenerating the fixture would otherwise pass by
    // coincidence on easy vectors and hide the drift.
    final expectedSha = fixture['model_sha256']! as String;
    final actualSha = _sha256File(model);
    expect(
      actualSha,
      expectedSha,
      reason: 'model changed without regenerating parity_vectors.json',
    );
  });

  test('TFLite output matches the host parity fixture', () {
    final fixture =
        jsonDecode(fixtureFile.readAsStringSync()) as Map<String, Object?>;
    final labels = (fixture['labels']! as List<Object?>).cast<String>();
    final tolerance = (fixture['tolerance']! as num).toDouble();
    final cases = (fixture['cases']! as List<Object?>)
        .cast<Map<String, Object?>>();

    final interpreter = Interpreter.fromFile(File(_modelPath));
    addTearDown(interpreter.close);
    interpreter.allocateTensors();

    final input = interpreter.getInputTensor(0);
    final output = interpreter.getOutputTensor(0);
    expect(input.shape, <int>[1, 88]);
    expect(output.shape, <int>[1, 35]);
    expect(input.type, TensorType.float32);
    expect(output.type, TensorType.float32);

    for (final testCase in cases) {
      final values = <double>[
        for (final value in (testCase['input']! as List<Object?>))
          (value! as num).toDouble(),
      ];
      final expected = <double>[
        for (final value in (testCase['expected_logits']! as List<Object?>))
          (value! as num).toDouble(),
      ];
      expect(values.length, 88);

      // Use the same calls the shipped recogniser uses: write through the
      // input tensor view, invoke, read the output view. flutter_litert's
      // `run()` convenience path writes nothing in this environment (its output
      // buffer stays all zeros), so testing it would gate on the wrong code.
      interpreter.getInputTensor(0).asFloat32View()
        ..setAll(0, Float32List.fromList(values));
      interpreter.invoke();
      final outputBuffer = interpreter.getOutputTensor(0).asFloat32View();

      final name = testCase['name'];
      for (var index = 0; index < expected.length; index++) {
        expect(
          outputBuffer[index],
          closeTo(expected[index], tolerance),
          reason: '$name logit[$index]',
        );
      }

      var bestIndex = 0;
      for (var index = 1; index < outputBuffer.length; index++) {
        if (outputBuffer[index] > outputBuffer[bestIndex]) {
          bestIndex = index;
        }
      }
      expect(bestIndex, testCase['expected_argmax'], reason: '$name argmax');
      expect(labels[bestIndex], testCase['expected_label']);
    }
  });
}

String _sha256File(File file) {
  final digest = _Sha256();
  final bytes = file.readAsBytesSync();
  digest.add(bytes);
  return digest.hex;
}

/// Minimal SHA-256 so this test adds no dependency.
///
/// The plan keeps `pubspec.yaml` under agent D, and a parity gate that needs a
/// new package is a gate that can be blocked for the wrong reason. This is the
/// standard FIPS 180-4 implementation; it is only used to compare digests.
class _Sha256 {
  static const List<int> _k = <int>[
    0x428a2f98,
    0x71374491,
    0xb5c0fbcf,
    0xe9b5dba5,
    0x3956c25b,
    0x59f111f1,
    0x923f82a4,
    0xab1c5ed5,
    0xd807aa98,
    0x12835b01,
    0x243185be,
    0x550c7dc3,
    0x72be5d74,
    0x80deb1fe,
    0x9bdc06a7,
    0xc19bf174,
    0xe49b69c1,
    0xefbe4786,
    0x0fc19dc6,
    0x240ca1cc,
    0x2de92c6f,
    0x4a7484aa,
    0x5cb0a9dc,
    0x76f988da,
    0x983e5152,
    0xa831c66d,
    0xb00327c8,
    0xbf597fc7,
    0xc6e00bf3,
    0xd5a79147,
    0x06ca6351,
    0x14292967,
    0x27b70a85,
    0x2e1b2138,
    0x4d2c6dfc,
    0x53380d13,
    0x650a7354,
    0x766a0abb,
    0x81c2c92e,
    0x92722c85,
    0xa2bfe8a1,
    0xa81a664b,
    0xc24b8b70,
    0xc76c51a3,
    0xd192e819,
    0xd6990624,
    0xf40e3585,
    0x106aa070,
    0x19a4c116,
    0x1e376c08,
    0x2748774c,
    0x34b0bcb5,
    0x391c0cb3,
    0x4ed8aa4a,
    0x5b9cca4f,
    0x682e6ff3,
    0x748f82ee,
    0x78a5636f,
    0x84c87814,
    0x8cc70208,
    0x90befffa,
    0xa4506ceb,
    0xbef9a3f7,
    0xc67178f2,
  ];

  final List<int> _h = <int>[
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, //
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];
  final List<int> _buffer = <int>[];
  int _length = 0;

  void add(List<int> bytes) {
    _length += bytes.length;
    _buffer.addAll(bytes);
    var offset = 0;
    while (_buffer.length - offset >= 64) {
      _compress(_buffer.sublist(offset, offset + 64));
      offset += 64;
    }
    if (offset > 0) {
      _buffer.removeRange(0, offset);
    }
  }

  String get hex {
    final bitLength = _length * 8;
    final padding = <int>[0x80];
    while ((_buffer.length + padding.length) % 64 != 56) {
      padding.add(0);
    }
    final lengthBytes = <int>[];
    for (var shift = 56; shift >= 0; shift -= 8) {
      lengthBytes.add((bitLength >> shift) & 0xff);
    }
    add(padding);
    add(lengthBytes);
    return _h.map((word) => word.toRadixString(16).padLeft(8, '0')).join();
  }

  void _compress(List<int> chunk) {
    final w = List<int>.filled(64, 0);
    for (var i = 0; i < 16; i++) {
      w[i] =
          (chunk[i * 4] << 24) |
          (chunk[i * 4 + 1] << 16) |
          (chunk[i * 4 + 2] << 8) |
          chunk[i * 4 + 3];
    }
    for (var i = 16; i < 64; i++) {
      final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = _h[0], b = _h[1], c = _h[2], d = _h[3];
    var e = _h[4], f = _h[5], g = _h[6], h = _h[7];
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ (~e & g);
      final temp1 = (h + s1 + ch + _k[i] + w[i]) & 0xffffffff;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }
    _h[0] = (_h[0] + a) & 0xffffffff;
    _h[1] = (_h[1] + b) & 0xffffffff;
    _h[2] = (_h[2] + c) & 0xffffffff;
    _h[3] = (_h[3] + d) & 0xffffffff;
    _h[4] = (_h[4] + e) & 0xffffffff;
    _h[5] = (_h[5] + f) & 0xffffffff;
    _h[6] = (_h[6] + g) & 0xffffffff;
    _h[7] = (_h[7] + h) & 0xffffffff;
  }

  int _rotr(int value, int bits) =>
      ((value >> bits) | (value << (32 - bits))) & 0xffffffff;
}
