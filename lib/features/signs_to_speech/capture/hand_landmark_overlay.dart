import 'package:material_ui/material_ui.dart';
import 'package:flutter_litert/flutter_litert.dart' show CoverFitTransform;

import '../landmarks/hand_observation.dart';

/// Paints the 21 landmarks and the detector box for each resolved hand over the
/// live preview.
///
/// Display only. It draws outside the recognition path, mirrors only to match
/// the front-camera preview texture, and never writes back into a landmark
/// vector: the overlay exists so a human can tell the pipeline is alive, not so
/// the product can read it.
class HandLandmarkOverlayPainter extends CustomPainter {
  HandLandmarkOverlayPainter({
    required this.extraction,
    required this.mirror,
    this.landmarkColor = const Color(0xFF7C4DFF),
    this.boxColor = const Color(0xCCFFD54F),
  });

  final HandExtraction? extraction;

  /// Whether the preview is mirrored. The camera texture is unmirrored, so the
  /// overlay has to be flipped with it or the landmarks would sit on the wrong
  /// side of a selfie view.
  final bool mirror;

  final Color landmarkColor;
  final Color boxColor;

  @override
  void paint(Canvas canvas, Size size) {
    final extraction = this.extraction;
    if (extraction == null || !extraction.hasSize) return;
    if (size.width <= 0 || size.height <= 0) return;

    final transform = CoverFitTransform.cover(
      sourceWidth: extraction.imageWidth.toDouble(),
      sourceHeight: extraction.imageHeight.toDouble(),
      viewWidth: size.width,
      viewHeight: size.height,
      mirror: mirror,
    );

    final dotPaint = Paint()..color = landmarkColor;
    final linePaint = Paint()
      ..color = landmarkColor
      ..strokeWidth = transform.scaleLength(2)
      ..strokeCap = StrokeCap.round;
    final boxPaint = Paint()
      ..color = boxColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = transform.scaleLength(2);

    for (final hand in extraction.hands) {
      final points = <Offset>[
        for (var index = 0; index < handLandmarkCount; index++)
          transform.map(
            hand.x(index) * extraction.imageWidth,
            hand.y(index) * extraction.imageHeight,
          ),
      ];

      for (final connection in handLandmarkConnections) {
        canvas.drawLine(
          points[connection[0]],
          points[connection[1]],
          linePaint,
        );
      }
      for (final point in points) {
        canvas.drawCircle(point, transform.scaleLength(3), dotPaint);
      }

      // The detector box is already in processed-image pixels, the same space
      // as the normalised landmarks times the extraction size.
      final box = hand.boundingBox;
      if (box != null) {
        canvas.drawRect(
          Rect.fromPoints(
            transform.map(box.left, box.top),
            transform.map(box.right, box.bottom),
          ),
          boxPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant HandLandmarkOverlayPainter oldDelegate) {
    return oldDelegate.extraction != extraction ||
        oldDelegate.mirror != mirror ||
        oldDelegate.landmarkColor != landmarkColor ||
        oldDelegate.boxColor != boxColor;
  }
}
