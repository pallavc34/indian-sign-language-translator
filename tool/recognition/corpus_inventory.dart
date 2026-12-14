// Corpus inventory audit shared by the scan CLI and the extraction harness.
//
// The corpus is private and never enters git. Everything here only reads it and
// reports a fingerprint, so a training run can name the exact bytes it consumed.
// Splitting this out of scan.dart keeps the audit logic in one place while the
// CLI stays a thin argument wrapper.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The frozen label order: A-Z then 1-9. Digit `0` is deliberately absent.
const List<String> canonicalLabels = <String>[
  'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', //
  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z',
  '1', '2', '3', '4', '5', '6', '7', '8', '9',
];

/// Frames per class observed in the 2026-11-27 audit.
const int auditedFramesPerClass = 1200;

/// JPEG byte sum observed in the 2026-11-27 audit.
const int auditedJpegBytes = 281946070;

/// A deterministic, non-cryptographic 64-bit digest.
///
/// FNV-1a answers "are these the same bytes I trained on?" without adding a
/// dependency. It is not a security primitive and nothing treats it as one.
class Fnv1a64 {
  int _hash = 0xcbf29ce484222325;

  void add(Iterable<int> bytes) {
    var hash = _hash;
    for (final byte in bytes) {
      hash ^= byte;
      // 0x100000001b3. Dart VM integers wrap on overflow, which is exactly the
      // modulo-2^64 arithmetic FNV-1a specifies.
      hash *= 0x100000001b3;
    }
    _hash = hash;
  }

  void addUtf8(String value) => add(utf8.encode(value));

  /// Formatting both 32-bit halves keeps the digest printable: a negative
  /// 64-bit Dart int has no single unsigned decimal/hex representation.
  String get hex {
    final high = (_hash >> 32).toUnsigned(32).toRadixString(16).padLeft(8, '0');
    final low = _hash.toUnsigned(32).toRadixString(16).padLeft(8, '0');
    return '$high$low';
  }
}

/// One class directory's audited contents.
final class ClassReport {
  ClassReport({
    required this.label,
    required this.frameCount,
    required this.byteCount,
    required this.width,
    required this.height,
  });

  final String label;
  final int frameCount;
  final int byteCount;
  final int width;
  final int height;

  Map<String, Object?> toJson() => <String, Object?>{
    'label': label,
    'frames': frameCount,
    'bytes': byteCount,
    'width': width,
    'height': height,
  };
}

/// The audit result, including every mismatch found.
final class ScanReport {
  ScanReport({
    required this.root,
    required this.classes,
    required this.problems,
    required this.inventoryDigest,
    required this.contentDigest,
  });

  final String root;
  final List<ClassReport> classes;
  final List<String> problems;

  /// Digest over class names, frame names and file sizes only. Cheap to
  /// recompute and stable across filesystems.
  final String inventoryDigest;

  /// Digest over the actual JPEG bytes, in canonical label/frame order.
  final String contentDigest;

  bool get ok => problems.isEmpty;

  int get totalFrames =>
      classes.fold<int>(0, (sum, entry) => sum + entry.frameCount);

  int get totalBytes =>
      classes.fold<int>(0, (sum, entry) => sum + entry.byteCount);

  Map<String, Object?> toJson() => <String, Object?>{
    'root': root,
    'ok': ok,
    'classes': classes.map((entry) => entry.toJson()).toList(),
    'class_count': classes.length,
    'total_frames': totalFrames,
    'total_bytes': totalBytes,
    'inventory_digest_fnv1a64': inventoryDigest,
    'content_digest_fnv1a64': contentDigest,
    'problems': problems,
  };
}

/// Audits [root] against the expected label set and frame count.
///
/// Returns every problem instead of throwing on the first: an operator fixing a
/// corpus wants the whole list. Callers decide whether a non-empty [problem]
/// list is fatal (it always is for training).
ScanReport scanCorpus({
  required Directory root,
  List<String> labels = canonicalLabels,
  int framesPerClass = auditedFramesPerClass,
  bool hashContent = true,
}) {
  final problems = <String>[];
  final reports = <ClassReport>[];
  final inventoryDigest = Fnv1a64();
  final contentDigest = Fnv1a64();
  final sizes = <String>{};

  inventoryDigest.addUtf8(
    'schema=1;labels=${labels.join(",")};frames=$framesPerClass',
  );

  if (!root.existsSync()) {
    return ScanReport(
      root: root.path,
      classes: const <ClassReport>[],
      problems: <String>['corpus root does not exist: ${root.path}'],
      inventoryDigest: inventoryDigest.hex,
      contentDigest: contentDigest.hex,
    );
  }

  final expectedLabels = labels.toSet();
  final present = <String>{};
  final entries = root.listSync(recursive: false)
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final entry in entries) {
    final name = basename(entry.path);
    if (name == '.DS_Store' || name.startsWith('.')) {
      continue;
    }
    if (entry is! Directory) {
      problems.add('unexpected file at corpus root: $name');
      continue;
    }
    if (!expectedLabels.contains(name)) {
      problems.add('unexpected class directory: $name');
      continue;
    }
    present.add(name);
  }
  for (final label in labels) {
    if (!present.contains(label)) {
      problems.add('missing class directory: $label');
    }
  }

  for (final label in labels) {
    final directory = Directory('${root.path}/$label');
    if (!directory.existsSync()) {
      continue;
    }

    final byFrame = <int, File>{};
    final names =
        directory
            .listSync(recursive: false)
            .map((entry) => basename(entry.path))
            .toList()
          ..sort();
    for (final name in names) {
      if (name == '.DS_Store' || name.startsWith('.')) {
        continue;
      }
      final match = RegExp(
        r'^(\d+)\.(jpg|jpeg|png)$',
        caseSensitive: false,
      ).firstMatch(name);
      if (match == null) {
        problems.add('$label: unexpected entry $name');
        continue;
      }
      final frame = int.parse(match.group(1)!);
      if (byFrame.containsKey(frame)) {
        problems.add('$label: duplicate frame number $frame');
        continue;
      }
      final file = File('${directory.path}/$name');
      if (!file.existsSync()) {
        problems.add('$label: $name is not a regular file');
        continue;
      }
      byFrame[frame] = file;
    }

    for (var frame = 0; frame < framesPerClass; frame++) {
      if (!byFrame.containsKey(frame)) {
        problems.add('$label: missing frame $frame');
      }
    }
    for (final frame in byFrame.keys) {
      if (frame < 0 || frame >= framesPerClass) {
        problems.add(
          '$label: frame $frame is outside 0..${framesPerClass - 1}',
        );
      }
    }

    var byteCount = 0;
    var width = 0;
    var height = 0;
    for (var frame = 0; frame < framesPerClass; frame++) {
      final file = byFrame[frame];
      if (file == null) {
        continue;
      }
      final bytes = file.readAsBytesSync();
      byteCount += bytes.length;
      inventoryDigest.addUtf8('$label/$frame.jpg:${bytes.length};');
      if (hashContent) {
        contentDigest.add(bytes);
      }
      // Reading every header would triple the I/O for no extra signal; the
      // first, middle and last frames catch a resized or re-encoded corpus.
      if (frame == 0 ||
          frame == framesPerClass ~/ 2 ||
          frame == framesPerClass - 1) {
        final dimensions = jpegDimensions(bytes);
        if (dimensions == null) {
          problems.add('$label: $frame.jpg is not a readable JPEG');
        } else {
          sizes.add('${dimensions.$1}x${dimensions.$2}');
          width = dimensions.$1;
          height = dimensions.$2;
        }
      }
    }
    reports.add(
      ClassReport(
        label: label,
        frameCount: byFrame.length,
        byteCount: byteCount,
        width: width,
        height: height,
      ),
    );
  }

  if (sizes.length > 1) {
    problems.add('inconsistent image sizes: ${sizes.toList()..sort()}');
  }

  return ScanReport(
    root: root.path,
    classes: reports,
    problems: problems,
    inventoryDigest: inventoryDigest.hex,
    contentDigest: contentDigest.hex,
  );
}

String basename(String path) {
  final normalized = path.replaceAll(r'\', '/');
  final index = normalized.lastIndexOf('/');
  return index < 0 ? normalized : normalized.substring(index + 1);
}

/// Reads width/height from a JPEG's SOF marker.
(int, int)? jpegDimensions(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
    return null;
  }
  var offset = 2;
  while (offset + 9 < bytes.length) {
    if (bytes[offset] != 0xFF) {
      offset++;
      continue;
    }
    final marker = bytes[offset + 1];
    if (marker == 0xD8 ||
        marker == 0xD9 ||
        (marker >= 0xD0 && marker <= 0xD7)) {
      offset += 2;
      continue;
    }
    final length = (bytes[offset + 2] << 8) | bytes[offset + 3];
    final isStartOfFrame =
        marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isStartOfFrame) {
      final height = (bytes[offset + 5] << 8) | bytes[offset + 6];
      final width = (bytes[offset + 7] << 8) | bytes[offset + 8];
      return (width, height);
    }
    offset += 2 + length;
  }
  return null;
}
