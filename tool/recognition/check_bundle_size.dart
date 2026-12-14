// Measures every TFLite asset inside an APK against the plan's 12 MB budget.
//
//   dart run tool/recognition/check_bundle_size.dart \
//       --apk build/app/outputs/flutter-apk/app-debug.apk --max-bytes 12000000
//
// The gate is about bytes that ship, not about a package cache: it reads the
// APK's own ZIP central directory, sums the uncompressed size of every `.tflite`
// entry (including models pulled in by plugins), and fails if the classifier
// asset itself is absent. A `.keep` sentinel is not a pass.
//
// Exit codes: 0 = within budget and classifier present, 1 = failed gate,
// 2 = usage or unreadable APK. `--self-test` builds a synthetic archive under
// the temp directory, so the ZIP parsing is verifiable without an APK or an
// Android SDK on this host.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const int _eocdSignature = 0x06054b50;
const int _centralSignature = 0x02014b50;
const String _classifierAsset = 'signs_to_speech_v1.tflite';
const int _usageExit = 2;

/// One stored/deflated file from the archive's central directory.
final class ZipEntry {
  const ZipEntry(this.name, this.uncompressedBytes, this.method);

  final String name;
  final int uncompressedBytes;
  final int method;
}

/// Parsed archive facts needed by the size gate.
final class ZipInventory {
  const ZipInventory(this.entries);

  final List<ZipEntry> entries;

  Iterable<ZipEntry> get tflite =>
      entries.where((entry) => entry.name.toLowerCase().endsWith('.tflite'));

  int get tfliteBytes =>
      tflite.fold<int>(0, (sum, entry) => sum + entry.uncompressedBytes);
}

ZipInventory readZipInventory(Uint8List bytes) {
  final eocd = _findEndOfCentralDirectory(bytes);
  if (eocd < 0) {
    throw const FormatException('no ZIP end-of-central-directory record');
  }
  final totalEntries = _u16(bytes, eocd + 10);
  final directorySize = _u32(bytes, eocd + 12);
  final directoryOffset = _u32(bytes, eocd + 16);
  if (directoryOffset + directorySize > bytes.length) {
    throw const FormatException('central directory is outside the file');
  }

  final entries = <ZipEntry>[];
  var offset = directoryOffset;
  for (var index = 0; index < totalEntries; index++) {
    if (offset + 46 > bytes.length ||
        _u32(bytes, offset) != _centralSignature) {
      throw FormatException('bad central directory entry at $offset');
    }
    final method = _u16(bytes, offset + 10);
    final compressed = _u32(bytes, offset + 20);
    final uncompressed = _u32(bytes, offset + 24);
    final nameLength = _u16(bytes, offset + 28);
    final extraLength = _u16(bytes, offset + 30);
    final commentLength = _u16(bytes, offset + 32);
    if (compressed == 0xFFFFFFFF || uncompressed == 0xFFFFFFFF) {
      // ZIP64 entries store sizes in an extra field. Nothing we ship is that
      // large, and guessing here would quietly under-count a model's bytes.
      throw const FormatException('ZIP64 entry is not supported by this gate');
    }
    final nameBytes = bytes.sublist(offset + 46, offset + 46 + nameLength);
    entries.add(
      ZipEntry(
        utf8.decode(nameBytes, allowMalformed: true),
        uncompressed,
        method,
      ),
    );
    offset += 46 + nameLength + extraLength + commentLength;
  }
  return ZipInventory(entries);
}

int _findEndOfCentralDirectory(Uint8List bytes) {
  // The trailing comment is at most 65,535 bytes, so the record must start
  // within that window of the end.
  final earliest = bytes.length - 22 - 65535;
  for (
    var offset = bytes.length - 22;
    offset >= 0 && offset >= earliest;
    offset--
  ) {
    if (_u32(bytes, offset) == _eocdSignature) {
      return offset;
    }
  }
  return -1;
}

int _u16(Uint8List bytes, int offset) =>
    bytes[offset] | (bytes[offset + 1] << 8);

int _u32(Uint8List bytes, int offset) =>
    bytes[offset] |
    (bytes[offset + 1] << 8) |
    (bytes[offset + 2] << 16) |
    (bytes[offset + 3] << 24);

Future<void> main(List<String> arguments) async {
  final options = _parse(arguments);
  if (options.selfTest) {
    exitCode = _runSelfTest();
    return;
  }
  if (options.apk == null || options.maxBytes == null) {
    _usage();
    exit(_usageExit);
  }

  final file = File(options.apk!);
  if (!file.existsSync()) {
    stderr.writeln('APK not found: ${options.apk}');
    exit(_usageExit);
  }

  final ZipInventory inventory;
  try {
    inventory = readZipInventory(file.readAsBytesSync());
  } on FormatException catch (error) {
    stderr.writeln('cannot read ${options.apk}: ${error.message}');
    exit(_usageExit);
  }

  final models = inventory.tflite.toList()
    ..sort((a, b) => b.uncompressedBytes.compareTo(a.uncompressedBytes));
  final total = inventory.tfliteBytes;
  final classifier = models
      .where((entry) => entry.name.contains(_classifierAsset))
      .toList();

  if (options.json) {
    stdout.writeln(
      const JsonEncoder.withIndent('  ').convert(<String, Object?>{
        'apk': options.apk,
        'apk_bytes': file.lengthSync(),
        'models': models
            .map(
              (entry) => <String, Object?>{
                'name': entry.name,
                'bytes': entry.uncompressedBytes,
              },
            )
            .toList(),
        'tflite_bytes': total,
        'max_bytes': options.maxBytes,
        'within_budget': total <= options.maxBytes!,
        'classifier_present': classifier.isNotEmpty,
      }),
    );
  } else {
    stdout.writeln('APK: ${options.apk} (${file.lengthSync()} bytes on disk)');
    for (final entry in models) {
      stdout.writeln(
        '  ${entry.uncompressedBytes.toString().padLeft(9)}  ${entry.name}',
      );
    }
    stdout.writeln('TFLite total: $total bytes (budget ${options.maxBytes})');
  }

  var failed = false;
  if (classifier.isEmpty) {
    stderr.writeln(
      'FAIL: no packaged $_classifierAsset. A sentinel or absent model is not a '
      'pass; the plan gate requires a real classifier asset.',
    );
    failed = true;
  }
  if (total > options.maxBytes!) {
    stderr.writeln(
      'FAIL: packaged TFLite assets total $total bytes, budget ${options.maxBytes}.',
    );
    failed = true;
  }
  if (failed) {
    exit(1);
  }
  stdout.writeln('bundle size gate OK');
}

final class _Options {
  String? apk;
  int? maxBytes;
  bool json = false;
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
      case '--apk':
        options.apk = next();
      case '--max-bytes':
        options.maxBytes = int.parse(next());
      case '--json':
        options.json = true;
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

void _usage() {
  stderr.writeln(
    'usage: dart run tool/recognition/check_bundle_size.dart --apk <path> '
    '--max-bytes <n> [--json] [--self-test]',
  );
}

// ---------------------------------------------------------------------------
// Self-test
// ---------------------------------------------------------------------------

int _runSelfTest() {
  final failures = <String>[];
  final temp = Directory.systemTemp.createTempSync('signs_bundle_selftest_');
  try {
    final apk = File('${temp.path}/app-debug.apk');
    apk.writeAsBytesSync(
      _storeZip(<String, List<int>>{
        'assets/flutter_assets/assets/models/signs_to_speech_v1.tflite':
            List<int>.filled(1000, 7),
        'assets/flutter_assets/assets/models/hand_detection.tflite':
            List<int>.filled(2339846, 1),
        'lib/arm64-v8a/libflutter.so': List<int>.filled(100, 0),
        'AndroidManifest.xml': List<int>.filled(50, 0),
      }),
    );

    try {
      final inventory = readZipInventory(apk.readAsBytesSync());
      if (inventory.tflite.length != 2) {
        failures.add(
          'expected 2 tflite entries, got ${inventory.tflite.length}',
        );
      }
      if (inventory.tfliteBytes != 2340846) {
        failures.add(
          'expected 2340846 tflite bytes, got ${inventory.tfliteBytes}',
        );
      }
      if (!inventory.entries.any(
        (entry) => entry.name.contains(_classifierAsset),
      )) {
        failures.add('classifier entry was not found');
      }
    } on FormatException catch (error) {
      failures.add('synthetic APK did not parse: ${error.message}');
    }

    // A truncated file must fail to parse rather than report zero models.
    final truncated = File('${temp.path}/truncated.apk')
      ..writeAsBytesSync(apk.readAsBytesSync().sublist(0, 30));
    try {
      readZipInventory(truncated.readAsBytesSync());
      failures.add('truncated archive parsed without error');
    } on FormatException {
      // expected
    }
  } finally {
    temp.deleteSync(recursive: true);
  }

  if (failures.isEmpty) {
    stdout.writeln('bundle size self-test OK');
    return 0;
  }
  stderr.writeln('bundle size self-test FAILED:');
  for (final failure in failures) {
    stderr.writeln('  - $failure');
  }
  return 1;
}

/// Builds a valid stored-only (uncompressed) ZIP, enough to exercise parsing.
Uint8List _storeZip(Map<String, List<int>> files) {
  final output = BytesBuilder();
  final central = BytesBuilder();
  var offset = 0;
  // CRC32 of each payload is required by the format but not read by this gate;
  // a zero CRC is legal for a test archive that is never extracted.
  for (final entry in files.entries) {
    final name = utf8.encode(entry.key);
    final payload = entry.value;
    final localOffset = offset;

    final local = BytesBuilder()
      ..add(_le32(0x04034b50))
      ..add(_le16(20))
      ..add(_le16(0))
      ..add(_le16(0)) // stored
      ..add(_le16(0))
      ..add(_le16(0))
      ..add(_le32(0)) // crc
      ..add(_le32(payload.length))
      ..add(_le32(payload.length))
      ..add(_le16(name.length))
      ..add(_le16(0))
      ..add(name)
      ..add(payload);
    final localBytes = local.takeBytes();
    output.add(localBytes);
    offset += localBytes.length;

    central
      ..add(_le32(_centralSignature))
      ..add(_le16(20))
      ..add(_le16(20))
      ..add(_le16(0))
      ..add(_le16(0))
      ..add(_le16(0))
      ..add(_le16(0))
      ..add(_le32(0))
      ..add(_le32(payload.length))
      ..add(_le32(payload.length))
      ..add(_le16(name.length))
      ..add(_le16(0))
      ..add(_le16(0))
      ..add(_le16(0))
      ..add(_le16(0))
      ..add(_le32(0))
      ..add(_le32(localOffset))
      ..add(name);
  }
  final centralBytes = central.takeBytes();
  output.add(centralBytes);
  final directoryOffset = offset;
  output
    ..add(_le32(_eocdSignature))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le16(files.length))
    ..add(_le16(files.length))
    ..add(_le32(centralBytes.length))
    ..add(_le32(directoryOffset))
    ..add(_le16(0));
  return output.takeBytes();
}

Uint8List _le16(int value) =>
    Uint8List.fromList(<int>[value & 0xff, (value >> 8) & 0xff]);

Uint8List _le32(int value) => Uint8List.fromList(<int>[
  value & 0xff,
  (value >> 8) & 0xff,
  (value >> 16) & 0xff,
  (value >> 24) & 0xff,
]);
