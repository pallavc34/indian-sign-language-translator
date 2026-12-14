// Audits the private ISL corpus before anything downstream trusts it.
//
// The corpus itself never enters git. This tool only reads it and reports an
// inventory fingerprint, so a later extraction run can be tied to the exact
// bytes it consumed:
//
//   dart run tool/recognition/scan.dart --root "$HOME/Downloads/data"
//
// Exit codes: 0 = inventory matches, 1 = mismatch, 2 = bad usage. A mismatch
// lists every problem it found rather than failing on the first one, because an
// operator fixing a corpus wants the whole picture.
//
// `--self-test` builds a synthetic tree under the system temp directory and
// exercises the pass and fail paths, so the audit logic is verifiable without
// the private corpus. The self-test never writes inside the repository.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'corpus_inventory.dart';

const int _usageExit = 2;

void _usage() {
  stderr.writeln(
    'usage: dart run tool/recognition/scan.dart --root <corpus> '
    '[--expect-classes 35] [--frames 1200] [--expect-bytes <n>] [--json] '
    '[--no-hash] [--self-test]',
  );
}

Future<void> main(List<String> arguments) async {
  final options = _parse(arguments);
  if (options.selfTest) {
    exitCode = _runSelfTest();
    return;
  }

  final rootPath = options.root;
  if (rootPath == null) {
    _usage();
    exit(_usageExit);
  }
  if (options.expectedClasses != canonicalLabels.length) {
    stderr.writeln(
      'refusing to scan: this build knows exactly '
      '${canonicalLabels.length} labels (A-Z, 1-9), got '
      '${options.expectedClasses}. Digit 0 is intentionally unsupported.',
    );
    exit(_usageExit);
  }

  final report = scanCorpus(
    root: Directory(rootPath),
    framesPerClass: options.framesPerClass,
    hashContent: !options.noHash,
  );

  // The byte total is a cross-check against the 2026-11-27 audit, not a
  // requirement: a corpus refresh should be a deliberate, visible change.
  if (options.expectedBytes != null &&
      report.totalBytes != options.expectedBytes) {
    report.problems.add(
      'JPEG byte sum ${report.totalBytes} != expected ${options.expectedBytes}',
    );
  }

  if (options.json) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report.toJson()));
  } else {
    stdout.writeln('corpus: ${report.root}');
    for (final entry in report.classes) {
      stdout.writeln(
        '  ${entry.label}: ${entry.frameCount} frames, ${entry.byteCount} bytes, '
        '${entry.width}x${entry.height}',
      );
    }
    stdout.writeln('classes: ${report.classes.length}');
    stdout.writeln('frames:  ${report.totalFrames}');
    stdout.writeln('bytes:   ${report.totalBytes}');
    stdout.writeln(
      'inventory digest (fnv1a64, sizes): ${report.inventoryDigest}',
    );
    if (!options.noHash) {
      stdout.writeln(
        'content digest (fnv1a64, bytes):  ${report.contentDigest}',
      );
    }
    if (report.totalBytes == auditedJpegBytes) {
      stdout.writeln('audit match: JPEG byte sum equals the 2026-11-27 audit');
    }
  }

  if (!report.ok) {
    stderr.writeln('CORPUS MISMATCH (${report.problems.length} problems):');
    for (final problem in report.problems.take(40)) {
      stderr.writeln('  - $problem');
    }
    if (report.problems.length > 40) {
      stderr.writeln('  ... and ${report.problems.length - 40} more');
    }
    exit(1);
  }
  stdout.writeln('corpus inventory OK');
}

final class _Options {
  String? root;
  int expectedClasses = canonicalLabels.length;
  int framesPerClass = auditedFramesPerClass;
  int? expectedBytes;
  bool json = false;
  bool noHash = false;
  bool selfTest = false;
}

_Options _parse(List<String> arguments) {
  final options = _Options();
  for (var i = 0; i < arguments.length; i++) {
    final argument = arguments[i];
    String next() {
      if (i + 1 >= arguments.length) {
        stderr.writeln('missing value for $argument');
        _usage();
        exit(_usageExit);
      }
      return arguments[++i];
    }

    switch (argument) {
      case '--root':
        options.root = next();
      case '--expect-classes':
        options.expectedClasses = int.parse(next());
      case '--frames':
        options.framesPerClass = int.parse(next());
      case '--expect-bytes':
        options.expectedBytes = int.parse(next());
      case '--json':
        options.json = true;
      case '--no-hash':
        options.noHash = true;
      case '--self-test':
        options.selfTest = true;
      case '--help' || '-h':
        _usage();
        exit(0);
      default:
        stderr.writeln('unknown argument: $argument');
        _usage();
        exit(_usageExit);
    }
  }
  return options;
}

// ---------------------------------------------------------------------------
// Self-test
// ---------------------------------------------------------------------------

/// Runs the audit against a generated corpus with 2 classes and 3 frames.
///
/// Deliberately small: the point is the invariant checking (missing frame,
/// extra class, wrong directory contents), not throughput.
int _runSelfTest() {
  final failures = <String>[];
  final temp = Directory.systemTemp.createTempSync('signs_scan_selftest_');
  try {
    final good = Directory('${temp.path}/good')..createSync(recursive: true);
    for (final label in <String>['A', 'B']) {
      final directory = Directory('${good.path}/$label')
        ..createSync(recursive: true);
      for (var frame = 0; frame < 3; frame++) {
        File('${directory.path}/$frame.jpg').writeAsBytesSync(_tinyJpeg());
      }
    }

    const labels = <String>['A', 'B'];
    final okReport = scanCorpus(root: good, labels: labels, framesPerClass: 3);
    if (!okReport.ok) {
      failures.add('clean corpus reported problems: ${okReport.problems}');
    }
    if (okReport.totalFrames != 6) {
      failures.add('expected 6 frames, got ${okReport.totalFrames}');
    }
    if (okReport.totalBytes != 6 * _tinyJpeg().length) {
      failures.add('byte sum mismatch: ${okReport.totalBytes}');
    }
    if (okReport.inventoryDigest.length != 16) {
      failures.add(
        'inventory digest is not 16 hex chars: '
        '${okReport.inventoryDigest}',
      );
    }

    final rerun = scanCorpus(root: good, labels: labels, framesPerClass: 3);
    if (rerun.contentDigest != okReport.contentDigest) {
      failures.add('content digest is not deterministic across runs');
    }

    File('${good.path}/B/2.jpg').deleteSync();
    final missingReport = scanCorpus(
      root: good,
      labels: labels,
      framesPerClass: 3,
    );
    if (!missingReport.problems.any((p) => p.contains('B: missing frame 2'))) {
      failures.add('missing frame was not reported');
    }

    File('${good.path}/B/3.jpg').writeAsBytesSync(_tinyJpeg());
    final extraReport = scanCorpus(
      root: good,
      labels: labels,
      framesPerClass: 3,
    );
    if (!extraReport.problems.any((p) => p.contains('outside 0..2'))) {
      failures.add('out-of-range frame was not reported');
    }

    Directory('${good.path}/C').createSync();
    final extraClass = scanCorpus(
      root: good,
      labels: labels,
      framesPerClass: 3,
    );
    if (!extraClass.problems.any(
      (p) => p.contains('unexpected class directory: C'),
    )) {
      failures.add('extra class directory was not reported');
    }

    File('${good.path}/A/notes.txt').writeAsStringSync('x');
    final junk = scanCorpus(root: good, labels: labels, framesPerClass: 3);
    if (!junk.problems.any(
      (p) => p.contains('A: unexpected entry notes.txt'),
    )) {
      failures.add('unexpected file was not reported');
    }

    final missingRoot = scanCorpus(
      root: Directory('${temp.path}/does-not-exist'),
      labels: <String>['A'],
      framesPerClass: 1,
      hashContent: false,
    );
    if (missingRoot.problems.isEmpty) {
      failures.add('missing root was not reported');
    }
  } finally {
    temp.deleteSync(recursive: true);
  }

  if (failures.isEmpty) {
    stdout.writeln('scan self-test OK');
    return 0;
  }
  stderr.writeln('scan self-test FAILED:');
  for (final failure in failures) {
    stderr.writeln('  - $failure');
  }
  return 1;
}

/// Smallest JPEG that still carries an SOF0 marker with a 4x4 frame.
Uint8List _tinyJpeg() {
  return Uint8List.fromList(<int>[
    0xFF, 0xD8, // SOI
    0xFF, 0xC0, 0x00, 0x11, 0x08, 0x00, 0x04, 0x00, 0x04, 0x03, //
    0x01, 0x11, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01,
    0xFF, 0xD9, // EOI
  ]);
}
