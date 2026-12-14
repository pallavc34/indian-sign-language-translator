import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/dictionary.dart';
import '../data/product_events.dart';

/// Placeholder shown when the transcript is empty. Kept identical to the
/// original keyboard screen so the existing widget anchor still describes the
/// same surface.
const String transcriptPlaceholder = 'Tap signs to build words...';

/// The shared transcript surface used by both the keyboard and the camera.
///
/// The text is directly editable, with clear, backspace, history, and speak
/// available regardless of how the text got there. Recognition only ever
/// appends through the controller, so editing never fights live input.
class TranscriptCard extends StatelessWidget {
  const TranscriptCard({
    super.key,
    required this.textController,
    required this.focusNode,
    required this.onChanged,
    required this.onClear,
    required this.onBackspace,
    required this.onSpeak,
    required this.onHistory,
    required this.speaking,
  });

  final TextEditingController textController;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final VoidCallback onBackspace;
  final VoidCallback onSpeak;
  final VoidCallback onHistory;
  final bool speaking;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.fromLTRB(18, 14, 8, 8),
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: textController,
            focusNode: focusNode,
            onChanged: onChanged,
            minLines: 1,
            maxLines: 4,
            keyboardType: TextInputType.multiline,
            textCapitalization: TextCapitalization.none,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w500,
              color: colors.onSurface,
            ),
            decoration: InputDecoration(
              hintText: transcriptPlaceholder,
              hintStyle: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w500,
                color: colors.onSurfaceVariant,
              ),
              border: InputBorder.none,
              isDense: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                onPressed: onClear,
                icon: const Icon(FluentIcons.delete_24_regular),
                tooltip: 'Clear Text',
              ),
              IconButton(
                onPressed: onBackspace,
                icon: const Icon(FluentIcons.backspace_24_regular),
                tooltip: 'Backspace',
              ),
              IconButton(
                onPressed: onHistory,
                icon: const Icon(FluentIcons.history_24_regular),
                tooltip: 'Session history',
              ),
              const SizedBox(width: 4),
              FilledButton.icon(
                onPressed: onSpeak,
                icon: Icon(
                  speaking
                      ? FluentIcons.stop_24_regular
                      : FluentIcons.speaker_2_24_regular,
                ),
                label: Text(speaking ? 'Stop' : 'Speak'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Visible status and suggestions that sit under the transcript.
///
/// Everything here is optional and non-destructive: a correction is a button,
/// a pause is a button, and a rejection is text. Nothing in this widget can edit
/// the transcript on its own.
class TranscriptSuggestions extends StatelessWidget {
  const TranscriptSuggestions({
    super.key,
    required this.suggestion,
    required this.boundarySuggested,
    required this.speechNotice,
    required this.errorMessage,
    required this.onAcceptCorrection,
    required this.onDismissCorrection,
    required this.onAddSpace,
  });

  final CorrectionSuggestion? suggestion;
  final bool boundarySuggested;
  final String? speechNotice;
  final String? errorMessage;
  final VoidCallback onAcceptCorrection;
  final VoidCallback onDismissCorrection;
  final VoidCallback onAddSpace;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final children = <Widget>[];

    final currentSuggestion = suggestion;
    if (currentSuggestion != null) {
      children.add(
        _SuggestionRow(
          icon: Icons.auto_fix_high,
          message:
              'Did you mean "${currentSuggestion.replacement}" instead of '
              '"${currentSuggestion.original}"?',
          actionLabel: 'Use',
          onAction: onAcceptCorrection,
          onDismiss: onDismissCorrection,
          color: colors.primary,
        ),
      );
    }

    if (boundarySuggested) {
      children.add(
        _SuggestionRow(
          icon: FluentIcons.arrow_enter_left_24_regular,
          message: 'Pause detected after a sign.',
          actionLabel: 'Add space',
          onAction: onAddSpace,
          color: colors.primary,
        ),
      );
    }

    final notice = speechNotice;
    if (notice != null) {
      children.add(
        _MessageRow(
          icon: FluentIcons.warning_24_regular,
          message: notice,
          color: colors.error,
        ),
      );
    }

    final error = errorMessage;
    if (error != null) {
      children.add(
        _MessageRow(
          icon: FluentIcons.error_circle_24_regular,
          message: error,
          color: colors.error,
        ),
      );
    }

    if (children.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({
    required this.icon,
    required this.message,
    required this.actionLabel,
    required this.onAction,
    required this.color,
    this.onDismiss,
  });

  final IconData icon;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;
  final VoidCallback? onDismiss;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message, style: TextStyle(color: color)),
          ),
          TextButton(onPressed: onAction, child: Text(actionLabel)),
          if (onDismiss != null)
            IconButton(
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 18),
              tooltip: 'Dismiss suggestion',
            ),
        ],
      ),
    );
  }
}

class _MessageRow extends StatelessWidget {
  const _MessageRow({
    required this.icon,
    required this.message,
    required this.color,
  });

  final IconData icon;
  final String message;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message, style: TextStyle(color: color)),
          ),
        ],
      ),
    );
  }
}

/// Visible "uncertain" status for a rejected frame.
///
/// Rejection is shown, never appended. The confidence is included so the user
/// can see whether the hand was close or the pose was not readable at all.
class RejectedSignBanner extends StatelessWidget {
  const RejectedSignBanner({super.key, required this.rejected});

  final RejectedRecognition rejected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = rejected.label.isEmpty ? 'Uncertain sign' : 'Uncertain';
    final confidence = (rejected.confidence * 100).clamp(0, 100).round();
    final detail = rejected.label.isEmpty
        ? 'Uncertain: ${rejectedReasonMessage(rejected.reason)}'
        : 'Uncertain: ${rejected.label} · $confidence% · '
              '${rejectedReasonMessage(rejected.reason)}';

    return Semantics(
      liveRegion: true,
      label: '$label: $detail',
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(FluentIcons.question_circle_24_regular, color: colors.error),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                detail,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
