import 'dart:convert';
import 'dart:typed_data';

import '../contracts.dart';

/// A recorded landmark sequence in the fixture wire format.
///
/// Only Contract 1 payloads are stored: no camera frames, no stills, no file
/// paths, no user text. A recording is a debugging and parity fixture, so it is
/// ephemeral, contains nothing that identifies the signer, and must never be
/// uploaded or handed to analytics.
///
/// JSON is the fixture format; a compact binary form for on-device capture would
/// be a separate versioned format, not a silent change to this one.
final class LandmarkRecording {
  LandmarkRecording({
    required this.frames,
    this.schemaVersion = LandmarkFrame.schemaVersion,
  }) : _extractorVersion = _uniformExtractorVersion(frames);

  /// Marker so a stray JSON file cannot be mistaken for a recording.
  static const String formatName = 'signs-to-speech-landmarks';

  /// Version of this JSON envelope. Bump when keys, not vectors, change.
  static const int formatVersion = 1;

  final List<LandmarkFrame> frames;

  /// The Contract 1 schema the frames were captured under.
  final int schemaVersion;

  final String _extractorVersion;

  /// The extractor build all frames came from. Recording mixes one session, so a
  /// mixed recording is a bug in the recorder rather than something replay
  /// should try to repair.
  String get extractorVersion => _extractorVersion;

  int get length => frames.length;

  bool get isEmpty => frames.isEmpty;

  String toJson() {
    return jsonEncode(<String, Object?>{
      'format': formatName,
      'formatVersion': formatVersion,
      'schemaVersion': schemaVersion,
      'extractorVersion': extractorVersion,
      'frames': <Object?>[
        for (final frame in frames)
          <String, Object?>{
            'timestampUs': frame.timestampUs,
            'leftPresent': frame.leftPresent,
            'rightPresent': frame.rightPresent,
            'values': frame.values.toList(growable: false),
          },
      ],
    });
  }

  /// Parses and validates a recording.
  ///
  /// Validation is strict on purpose: a frame with the wrong length or a
  /// non-finite value is a corrupt fixture, and replaying it would produce
  /// meaningless but plausible features.
  factory LandmarkRecording.fromJson(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      throw FormatException('Not a landmark recording: ${error.message}');
    }
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Recording must be a JSON object.');
    }
    if (decoded['format'] != formatName) {
      throw FormatException(
        'Recording format must be "$formatName", got "${decoded['format']}".',
      );
    }
    final int formatVersion = _requireInt(decoded, 'formatVersion');
    if (formatVersion != LandmarkRecording.formatVersion) {
      throw FormatException(
        'Unsupported recording format version $formatVersion; '
        'this build reads $LandmarkRecording.formatVersion.',
      );
    }
    final int schemaVersion = _requireInt(decoded, 'schemaVersion');
    if (schemaVersion != LandmarkFrame.schemaVersion) {
      throw FormatException(
        'Unsupported Contract 1 schema $schemaVersion; '
        'this build reads ${LandmarkFrame.schemaVersion}.',
      );
    }
    final String extractorVersion =
        decoded['extractorVersion'] as String? ?? '';
    final rawFrames = decoded['frames'];
    if (rawFrames is! List<Object?>) {
      throw const FormatException('Recording needs a "frames" list.');
    }

    final frames = <LandmarkFrame>[];
    for (var index = 0; index < rawFrames.length; index++) {
      final rawFrame = rawFrames[index];
      if (rawFrame is! Map<String, Object?>) {
        throw FormatException('Frame $index is not a JSON object.');
      }
      final rawValues = rawFrame['values'];
      if (rawValues is! List<Object?>) {
        throw FormatException('Frame $index has no "values" list.');
      }
      if (rawValues.length != LandmarkFrame.valueCount) {
        throw FormatException(
          'Frame $index has ${rawValues.length} values; '
          'Contract 1 needs ${LandmarkFrame.valueCount}.',
        );
      }
      final values = Float32List(LandmarkFrame.valueCount);
      for (var valueIndex = 0; valueIndex < rawValues.length; valueIndex++) {
        final rawValue = rawValues[valueIndex];
        if (rawValue is! num || !rawValue.isFinite) {
          throw FormatException(
            'Frame $index value $valueIndex is not a finite number.',
          );
        }
        values[valueIndex] = rawValue.toDouble();
      }
      frames.add(
        LandmarkFrame(
          values: values,
          leftPresent: _requireBool(rawFrame, 'leftPresent', index),
          rightPresent: _requireBool(rawFrame, 'rightPresent', index),
          timestampUs: _requireInt(rawFrame, 'timestampUs', frame: index),
          extractorVersion: extractorVersion,
        ),
      );
    }

    return LandmarkRecording(frames: frames, schemaVersion: schemaVersion);
  }

  static String _uniformExtractorVersion(List<LandmarkFrame> frames) {
    if (frames.isEmpty) return '';
    final version = frames.first.extractorVersion;
    for (final frame in frames) {
      if (frame.extractorVersion != version) {
        throw ArgumentError(
          'A recording must come from one extractor build; found '
          '"$version" and "${frame.extractorVersion}".',
        );
      }
    }
    return version;
  }

  static int _requireInt(Map<String, Object?> json, String key, {int? frame}) {
    final value = json[key];
    if (value is! int) {
      final where = frame == null ? 'Recording' : 'Frame $frame';
      throw FormatException('$where "$key" must be an integer.');
    }
    return value;
  }

  static bool _requireBool(Map<String, Object?> json, String key, int frame) {
    final value = json[key];
    if (value is! bool) {
      throw FormatException('Frame $frame "$key" must be a boolean.');
    }
    return value;
  }
}
