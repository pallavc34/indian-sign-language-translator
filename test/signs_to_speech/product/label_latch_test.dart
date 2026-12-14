import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/label_latch.dart';

void main() {
  const microsecond = 1000; // one millisecond in microseconds
  const frameGap = 100 * microsecond;

  LabelCommit? feed(
    LabelLatch latch,
    String label, {
    required int timestampUs,
    bool accepted = true,
    bool handPresent = true,
    double confidence = 0.95,
  }) {
    return latch.observe(
      label: label,
      confidence: confidence,
      accepted: accepted,
      handPresent: handPresent,
      timestampUs: timestampUs,
      modelVersion: 'test-model-v1',
    );
  }

  test('a held label commits once after the 300 ms dwell', () {
    final latch = LabelLatch();
    final commits = <LabelCommit>[];

    for (var frame = 0; frame <= 10; frame++) {
      final commit = feed(latch, 'L', timestampUs: frame * frameGap);
      if (commit != null) {
        commits.add(commit);
      }
    }

    expect(commits, hasLength(1));
    expect(commits.single.label, 'L');
    // The dwell started at 0 ms and completed on the frame at 300 ms.
    expect(commits.single.timestampUs, 300 * microsecond);
    expect(commits.single.modelVersion, 'test-model-v1');
  });

  test('a dwell shorter than 300 ms never commits', () {
    final latch = LabelLatch();

    expect(feed(latch, 'L', timestampUs: 0), isNull);
    expect(feed(latch, 'L', timestampUs: 100 * microsecond), isNull);
    expect(feed(latch, 'L', timestampUs: 200 * microsecond), isNull);

    // A rejected frame clears the candidate, so the partial dwell is lost.
    expect(
      feed(latch, 'L', timestampUs: 250 * microsecond, accepted: false),
      isNull,
    );
    expect(feed(latch, 'L', timestampUs: 300 * microsecond), isNull);
    expect(feed(latch, 'L', timestampUs: 550 * microsecond), isNull);
  });

  test('release then hold again commits a second L', () {
    final latch = LabelLatch();
    final commits = <LabelCommit>[];

    void add(LabelCommit? commit) {
      if (commit != null) {
        commits.add(commit);
      }
    }

    // First hold: commits at 300 ms.
    for (var frame = 0; frame <= 3; frame++) {
      add(feed(latch, 'L', timestampUs: frame * frameGap));
    }
    // Keep holding: still one commit.
    for (var frame = 4; frame <= 8; frame++) {
      add(feed(latch, 'L', timestampUs: frame * frameGap));
    }
    // Release: below threshold/absent for at least 250 ms.
    add(feed(latch, 'L', timestampUs: 1000 * microsecond, accepted: false));
    add(feed(latch, 'L', timestampUs: 1300 * microsecond, accepted: false));
    // Hold again: a fresh dwell, then a second commit.
    for (var frame = 14; frame <= 17; frame++) {
      add(feed(latch, 'L', timestampUs: frame * frameGap));
    }

    expect(commits.map((commit) => commit.label), <String>['L', 'L']);
  });

  test(
    'a dropout shorter than 250 ms does not re-commit the latched label',
    () {
      final latch = LabelLatch();

      expect(feed(latch, 'L', timestampUs: 0), isNull);
      expect(feed(latch, 'L', timestampUs: 300 * microsecond), isNotNull);

      // 100 ms of rejection then the same label returns: still latched.
      expect(
        feed(latch, 'L', timestampUs: 400 * microsecond, accepted: false),
        isNull,
      );
      for (var frame = 5; frame <= 20; frame++) {
        expect(feed(latch, 'L', timestampUs: frame * frameGap), isNull);
      }
    },
  );

  test('a different accepted label may rearm during the previous latch', () {
    final latch = LabelLatch();

    expect(feed(latch, 'L', timestampUs: 0), isNull);
    expect(feed(latch, 'L', timestampUs: 300 * microsecond), isNotNull);

    expect(feed(latch, 'A', timestampUs: 400 * microsecond), isNull);
    expect(feed(latch, 'A', timestampUs: 500 * microsecond), isNull);
    final commit = feed(latch, 'A', timestampUs: 700 * microsecond);

    expect(commit, isNotNull);
    expect(commit!.label, 'A');
    expect(latch.latchedLabel, 'A');
  });

  test('rejected and absent observations never commit', () {
    final latch = LabelLatch();

    for (var frame = 0; frame <= 20; frame++) {
      expect(
        feed(latch, 'L', timestampUs: frame * frameGap, accepted: false),
        isNull,
      );
      expect(
        feed(
          latch,
          'L',
          timestampUs: frame * frameGap + frameGap ~/ 2,
          accepted: true,
          handPresent: false,
        ),
        isNull,
      );
    }
    expect(latch.latchedLabel, isNull);
  });

  test('a long gap between weak frames still expires the latch', () {
    final latch = LabelLatch();

    expect(feed(latch, 'L', timestampUs: 0), isNull);
    expect(feed(latch, 'L', timestampUs: 300 * microsecond), isNotNull);

    // One weak frame starts the release interval, and the next observation is
    // far past 250 ms. The latch must expire even though only one weak frame was
    // seen, otherwise a background pause would swallow the next letter.
    expect(
      feed(latch, 'L', timestampUs: 400 * microsecond, accepted: false),
      isNull,
    );
    expect(feed(latch, 'L', timestampUs: 800 * microsecond), isNull);
    final commit = feed(latch, 'L', timestampUs: 1100 * microsecond);

    expect(commit, isNotNull);
    expect(commit!.label, 'L');
  });

  test('custom dwell and release windows are honoured', () {
    final latch = LabelLatch(
      config: const LatchConfig(
        dwell: Duration(milliseconds: 100),
        release: Duration(milliseconds: 50),
      ),
    );

    expect(feed(latch, 'A', timestampUs: 0), isNull);
    expect(feed(latch, 'A', timestampUs: 100 * microsecond), isNotNull);
    expect(
      feed(latch, 'A', timestampUs: 120 * microsecond, accepted: false),
      isNull,
    );
    expect(feed(latch, 'A', timestampUs: 200 * microsecond), isNull);
    expect(feed(latch, 'A', timestampUs: 300 * microsecond), isNotNull);
  });

  test('reset clears candidate and latch', () {
    final latch = LabelLatch();
    expect(feed(latch, 'L', timestampUs: 0), isNull);
    expect(feed(latch, 'L', timestampUs: 300 * microsecond), isNotNull);
    expect(latch.latchedLabel, 'L');

    latch.reset();

    expect(latch.latchedLabel, isNull);
    expect(latch.candidateLabel, isNull);
    expect(feed(latch, 'L', timestampUs: 310 * microsecond), isNull);
    expect(feed(latch, 'L', timestampUs: 610 * microsecond), isNotNull);
  });
}
