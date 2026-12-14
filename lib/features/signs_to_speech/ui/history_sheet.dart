import 'package:material_ui/material_ui.dart';

import '../data/transcript_controller.dart';

/// In-memory session history. No disk, no analytics, cleared with the session.
class HistorySheet extends StatelessWidget {
  const HistorySheet({super.key, required this.controller});

  final SignsToSpeechController controller;

  @override
  Widget build(BuildContext context) {
    final entries = controller.history;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Session history',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  onPressed: entries.isEmpty ? null : controller.clearHistory,
                  child: const Text('Clear history'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Kept in memory only. It is cleared when the app session ends.',
            ),
            const SizedBox(height: 8),
            if (entries.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('No transcript history yet.'),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(entry.text),
                      subtitle: Text(
                        entry.spoken ? 'Spoken' : 'Cleared without speaking',
                      ),
                      trailing: TextButton(
                        onPressed: () {
                          controller.restoreHistory(entry);
                          Navigator.of(context).pop();
                        },
                        child: const Text('Use'),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
