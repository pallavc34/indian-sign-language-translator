import 'package:material_ui/material_ui.dart';

import '../landmarks/hand_observation.dart';
import 'camera_landmark_source.dart';
import 'frame_source.dart';
import 'hand_landmark_overlay.dart';

/// Live preview with the hand-landmark overlay on top.
///
/// This widget never starts or stops capture. The screen above calls
/// [CameraLandmarkSource.start] from an explicit user action and stops on mode
/// switch, route pop, app pause, permission denial, and dispose. Opening the
/// camera because a widget mounted would break that rule, so the preview only
/// renders whatever state the source is already in.
class CameraLandmarkPreview extends StatelessWidget {
  const CameraLandmarkPreview({
    super.key,
    required this.source,
    this.placeholder,
  });

  final CameraLandmarkSource source;

  /// Shown while the camera is closed. Defaults to a quiet dark panel so the
  /// overlay area does not jump when capture starts.
  final Widget? placeholder;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CameraPreviewSpec?>(
      valueListenable: source.preview,
      builder: (context, spec, _) {
        if (spec == null) {
          return placeholder ??
              const ColoredBox(
                color: Color(0xFF10131A),
                child: SizedBox.expand(),
              );
        }
        return spec.build(
          ValueListenableBuilder<HandExtraction?>(
            valueListenable: source.overlay,
            builder: (context, extraction, _) {
              return CustomPaint(
                painter: HandLandmarkOverlayPainter(
                  extraction: extraction,
                  mirror: spec.mirror,
                ),
                child: const SizedBox.expand(),
              );
            },
          ),
        );
      },
    );
  }
}
