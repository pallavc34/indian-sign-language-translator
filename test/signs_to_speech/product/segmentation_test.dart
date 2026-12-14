import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/recognizer/segmentation.dart';

void main() {
  const millisecond = 1000;

  test('a pause after a commit raises one boundary suggestion', () {
    final segmenter = PauseSegmenter();
    segmenter.onCommit();

    expect(segmenter.observe(handPresent: false, timestampUs: 0), isFalse);
    expect(
      segmenter.observe(handPresent: false, timestampUs: 600 * millisecond),
      isFalse,
    );
    expect(
      segmenter.observe(handPresent: false, timestampUs: 700 * millisecond),
      isTrue,
    );
    // The same pause must not keep suggesting spaces.
    expect(
      segmenter.observe(handPresent: false, timestampUs: 1200 * millisecond),
      isFalse,
    );
  });

  test('a short pause is not a boundary', () {
    final segmenter = PauseSegmenter();
    segmenter.onCommit();

    expect(segmenter.observe(handPresent: false, timestampUs: 0), isFalse);
    expect(
      segmenter.observe(handPresent: false, timestampUs: 500 * millisecond),
      isFalse,
    );
    expect(
      segmenter.observe(handPresent: true, timestampUs: 600 * millisecond),
      isFalse,
    );
    // The hand returning cancels the pause; absence has to restart.
    expect(
      segmenter.observe(handPresent: false, timestampUs: 700 * millisecond),
      isFalse,
    );
    expect(
      segmenter.observe(handPresent: false, timestampUs: 1401 * millisecond),
      isTrue,
    );
  });

  test('no pause is suggested without a preceding commit', () {
    final segmenter = PauseSegmenter();

    expect(segmenter.observe(handPresent: false, timestampUs: 0), isFalse);
    expect(
      segmenter.observe(handPresent: false, timestampUs: 5000 * millisecond),
      isFalse,
    );
  });

  test('a second boundary needs another commit', () {
    final segmenter = PauseSegmenter();
    segmenter.onCommit();

    expect(segmenter.observe(handPresent: false, timestampUs: 0), isFalse);
    expect(
      segmenter.observe(handPresent: false, timestampUs: 700 * millisecond),
      isTrue,
    );

    // Hand returns; no new commit yet.
    expect(
      segmenter.observe(handPresent: true, timestampUs: 800 * millisecond),
      isFalse,
    );
    expect(
      segmenter.observe(handPresent: false, timestampUs: 900 * millisecond),
      isFalse,
    );
    expect(
      segmenter.observe(handPresent: false, timestampUs: 1700 * millisecond),
      isFalse,
    );

    segmenter.onCommit();
    expect(
      segmenter.observe(handPresent: false, timestampUs: 1800 * millisecond),
      isFalse,
    );
    expect(
      segmenter.observe(handPresent: false, timestampUs: 2600 * millisecond),
      isTrue,
    );
  });

  test('reset forgets the pending pause', () {
    final segmenter = PauseSegmenter();
    segmenter.onCommit();
    expect(segmenter.observe(handPresent: false, timestampUs: 0), isFalse);

    segmenter.reset();

    expect(
      segmenter.observe(handPresent: false, timestampUs: 1000 * millisecond),
      isFalse,
    );
  });
}
