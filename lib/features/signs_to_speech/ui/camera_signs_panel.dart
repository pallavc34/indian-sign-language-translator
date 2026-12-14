import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../contracts.dart';
import '../data/product_events.dart';
import '../data/transcript_controller.dart';
import '../recognizer/behaviour.dart';
import '../recognizer/recognition_engine.dart';
import 'transcript_card.dart';

/// Camera-mode controls and live recognition status.
///
/// This widget deliberately has no camera preview: sensing is behind the
/// [LandmarkSource] port and C never imports a camera plugin. It shows what the
/// recogniser currently believes, the confidence, and an explicit SPACE action.
/// A rejected or uncertain pose is always visible here and is never appended to
/// the transcript.
class CameraSignsPanel extends StatelessWidget {
  const CameraSignsPanel({super.key, required this.controller, this.preview});

  final SignsToSpeechController controller;

  /// Optional live preview supplied by integration, e.g. the sensing merge's
  /// `CameraLandmarkPreview`. It must render the same source the controller's
  /// engine runs against; this panel never starts or stops it.
  final Widget? preview;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final status = controller.engineStatus;
    final live = controller.liveResult;
    final rejected = controller.lastRejected;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        _StatusCard(
          status: status,
          live: live,
          rejected: rejected,
          onStart: controller.startCamera,
          onStop: controller.stopCamera,
        ),
        if (preview != null) ...[
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: AspectRatio(aspectRatio: 3 / 4, child: preview),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          signsToSpeechCameraScope,
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        const Text(
          'The recogniser was trained with one signer. Accuracy on other hands '
          'is unknown, and N, S, and U can be unreliable when the hands occlude '
          'each other.',
        ),
        const SizedBox(height: 8),
        const Text(
          'Everything runs on this device. Transcript, frames, and landmarks '
          'are never uploaded.',
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: controller.addSpace,
              icon: const Icon(FluentIcons.arrow_enter_left_24_regular),
              label: const Text('Add space'),
            ),
            if (controller.correctionSuggestion != null)
              OutlinedButton.icon(
                onPressed: controller.acceptCorrection,
                icon: const Icon(Icons.auto_fix_high),
                label: Text(
                  'Use "${controller.correctionSuggestion!.replacement}"',
                ),
              ),
          ],
        ),
        if (rejected != null) ...[
          const SizedBox(height: 12),
          RejectedSignBanner(rejected: rejected),
        ],
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.status,
    required this.live,
    required this.rejected,
    required this.onStart,
    required this.onStop,
  });

  final RecognitionEngineStatus status;
  final RecognitionResult? live;
  final RejectedRecognition? rejected;
  final Future<void> Function() onStart;
  final Future<void> Function() onStop;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final running = status.isRunning || status.isStarting;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _statusMessage(status),
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
              const SizedBox(width: 8),
              if (running)
                OutlinedButton.icon(
                  onPressed: () => unawaited(onStop()),
                  icon: const Icon(FluentIcons.stop_24_regular),
                  label: const Text('Stop'),
                )
              else
                FilledButton.icon(
                  onPressed: () => unawaited(onStart()),
                  icon: const Icon(FluentIcons.camera_24_regular),
                  label: const Text('Start camera'),
                ),
            ],
          ),
          const SizedBox(height: 16),
          _LiveSign(status: status, live: live, rejected: rejected),
        ],
      ),
    );
  }

  String _statusMessage(RecognitionEngineStatus status) {
    return switch (status.state) {
      RecognitionEngineState.idle => 'Camera is off.',
      RecognitionEngineState.starting =>
        'Loading the model and starting the camera...',
      RecognitionEngineState.running =>
        'Camera running. Hold a sign steady for a moment.',
      RecognitionEngineState.stopped =>
        'Camera stopped. Start it again to '
            'continue signing, or use the keyboard.',
      RecognitionEngineState.unavailable =>
        status.message.isEmpty ? 'Camera is unavailable.' : status.message,
    };
  }
}

class _LiveSign extends StatelessWidget {
  const _LiveSign({
    required this.status,
    required this.live,
    required this.rejected,
  });

  final RecognitionEngineStatus status;
  final RecognitionResult? live;
  final RejectedRecognition? rejected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accepted = live != null && live!.accepted;
    final label = accepted && live!.label.isNotEmpty ? live!.label : '—';
    final confidence = accepted
        ? live!.confidence
        : (rejected?.confidence ?? 0);
    final statusText = _statusText();

    return Semantics(
      liveRegion: true,
      label: 'Current sign $label. $statusText',
      child: Row(
        children: [
          Container(
            width: 96,
            height: 96,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 44,
                fontWeight: FontWeight.w600,
                color: accepted ? colors.onSurface : colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  statusText,
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    color: accepted
                        ? colors.onSurface
                        : colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                // The progress bar's own semanticsValue must stay numeric: the
                // framework asserts on anything else. The spoken percentage is
                // attached to a wrapping label instead, and the bar is excluded
                // so a screen reader announces the confidence once.
                Semantics(
                  label: 'Confidence ${(confidence * 100).round()} percent',
                  child: ExcludeSemantics(
                    child: LinearProgressIndicator(
                      value: confidence.clamp(0.0, 1.0),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Confidence ${(confidence * 100).round()}%',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _statusText() {
    final current = live;
    if (status.isUnavailable) {
      return 'Recognition unavailable';
    }
    if (!status.isRunning) {
      return 'Camera off';
    }
    if (current == null) {
      return rejected == null
          ? 'Waiting for a hand'
          : rejectedReasonMessage(rejected!.reason);
    }
    if (current.accepted) {
      return 'Recognised';
    }
    if (current.label.isEmpty) {
      return rejected == null
          ? 'Uncertain'
          : rejectedReasonMessage(rejected!.reason);
    }
    return 'Uncertain: ${current.label}';
  }
}
