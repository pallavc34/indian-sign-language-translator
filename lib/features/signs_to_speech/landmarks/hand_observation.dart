import 'dart:typed_data';
import 'dart:ui' show Rect;

/// Landmarks the MediaPipe hand model emits per hand.
const int handLandmarkCount = 21;

/// Hand landmarks that share an edge, in index order, for the preview overlay.
///
/// This is MediaPipe's hand topology, not the contract: nothing in the
/// recognition path reads it.
const List<List<int>> handLandmarkConnections = <List<int>>[
  <int>[0, 1],
  <int>[1, 2],
  <int>[2, 3],
  <int>[3, 4],
  <int>[0, 5],
  <int>[5, 6],
  <int>[6, 7],
  <int>[7, 8],
  <int>[5, 9],
  <int>[9, 10],
  <int>[10, 11],
  <int>[11, 12],
  <int>[9, 13],
  <int>[13, 14],
  <int>[14, 15],
  <int>[15, 16],
  <int>[13, 17],
  <int>[17, 18],
  <int>[18, 19],
  <int>[19, 20],
  <int>[0, 17],
];

/// Landmark indices the contract uses as anchors.
const int wristLandmarkIndex = 0;

/// Middle-finger MCP. `wrist -> middle MCP` is the palm length that Contract 1
/// divides by, so this index and [wristLandmarkIndex] are part of the versioned
/// feature definition, not an implementation detail.
const int middleMcpLandmarkIndex = 9;

/// Which hand a detection says it is.
///
/// This is the detector's handedness label. Contract 1 slots are keyed on it,
/// so a frame that lists the hands in the other order cannot swap them.
enum HandSide { left, right }

/// One detected hand, in upright unmirrored image coordinates.
///
/// [coordinates] holds `x, y` pairs for landmarks `0..20` normalised to the
/// processed image (`0..1`). The processed image is the frame after orientation
/// correction and the detector's downscale, i.e. exactly the space the detector
/// reported its pixels in; [imageWidth] and [imageHeight] are its size. Depth is
/// not carried at all: Contract 1's V1 safety rule excludes raw `z`, because
/// mixing image-pixel XY with model depth units is a silent unit bug.
final class HandObservation {
  HandObservation({
    required this.side,
    required this.coordinates,
    required this.score,
    required this.imageWidth,
    required this.imageHeight,
    this.boundingBox,
  }) : assert(
         coordinates.length == handLandmarkCount * 2,
         'a hand observation needs exactly $handLandmarkCount x, y pairs',
       );

  final HandSide side;

  /// Flattened `x, y` pairs, landmark index order. Treat as read-only: the
  /// extractor owns the buffer and hands it over without a copy.
  final Float32List coordinates;

  /// Detector confidence for this hand, `[0, 1]`. Used to break ties when two
  /// detections claim the same slot; it is not part of the contract vector.
  final double score;

  final int imageWidth;
  final int imageHeight;

  /// Detector box in processed-image pixels, for the preview overlay only.
  final Rect? boundingBox;

  bool get hasCanonicalShape => coordinates.length == handLandmarkCount * 2;

  double x(int landmark) => coordinates[landmark * 2];

  double y(int landmark) => coordinates[landmark * 2 + 1];

  /// Wrist position before per-hand normalisation. Contract 1 builds the
  /// inter-hand wrist delta from these, because normalising a hand puts its
  /// wrist at the origin.
  double get wristX => x(wristLandmarkIndex);

  double get wristY => y(wristLandmarkIndex);

  @override
  String toString() =>
      'HandObservation(${side.name}, score: '
      '${score.toStringAsFixed(3)}, $imageWidth x $imageHeight)';
}

/// Everything one captured frame produced, including its size when nothing was
/// detected.
///
/// The size travels with the hands so the overlay can still map coordinates on
/// a frame where the detector found nothing (or found a hand it had to reject).
final class HandExtraction {
  const HandExtraction({
    required this.hands,
    required this.imageWidth,
    required this.imageHeight,
  });

  final List<HandObservation> hands;

  /// Size of the processed image the coordinates are normalised against. Zero
  /// when the frame layout could not be decoded, in which case [hands] is empty
  /// too and the caller has nothing to draw.
  final int imageWidth;
  final int imageHeight;

  static const HandExtraction empty = HandExtraction(
    hands: <HandObservation>[],
    imageWidth: 0,
    imageHeight: 0,
  );

  bool get isEmpty => hands.isEmpty;
  bool get hasSize => imageWidth > 0 && imageHeight > 0;
}
