/// A visible, user-acceptable spelling correction.
///
/// [start] and [end] are offsets into the transcript at suggestion time, so
/// accepting a suggestion edits exactly the token the user saw.
final class CorrectionSuggestion {
  const CorrectionSuggestion({
    required this.original,
    required this.replacement,
    required this.start,
    required this.end,
  });

  /// The token as typed or signed, with its original casing.
  final String original;

  /// The dictionary word, cased to match [original].
  final String replacement;

  /// Inclusive start offset of [original] in the transcript.
  final int start;

  /// Exclusive end offset of [original] in the transcript.
  final int end;

  /// Stable identity for a dismissal. Editing the surrounding text produces a
  /// different key, which re-enables the suggestion.
  String get key => '$start:$end:$original->$replacement';
}

/// Conservative dictionary correction that only ever suggests, never rewrites.
///
/// The rule is intentionally narrow: a token is a candidate only when exactly
/// one dictionary word starts with it and is longer than it. That makes "HELL"
/// suggest "HELLO" while "HEL" stays silent because both HELP and HELLO match.
/// A token that is already a dictionary word, or shorter than
/// [_minimumTokenLength], is left alone. No replacement is ever applied here;
/// the transcript owner must apply a user-accepted [CorrectionSuggestion].
final class ConservativeDictionary {
  const ConservativeDictionary({this.words = defaultCorrectableWords});

  /// Words that fingerspelling is expected to produce. Kept short and common on
  /// purpose: every extra word makes an accidental suggestion more likely.
  static const List<String> defaultCorrectableWords = <String>[
    'AFTERNOON',
    'BATHROOM',
    'BROTHER',
    'BYE',
    'COLLEGE',
    'DOCTOR',
    'EVENING',
    'FAMILY',
    'FATHER',
    'FINE',
    'FOOD',
    'FRIEND',
    'GOOD',
    'GOODBYE',
    'HAPPY',
    'HELLO',
    'HELP',
    'HOME',
    'HOSPITAL',
    'HUNGRY',
    'KNOW',
    'LOVE',
    'MORNING',
    'MOTHER',
    'NAME',
    'NIGHT',
    'PAIN',
    'PLEASE',
    'SCHOOL',
    'SISTER',
    'SORRY',
    'STUDENT',
    'TEACHER',
    'THANK',
    'THANKS',
    'THIRSTY',
    'TIME',
    'TODAY',
    'TOMORROW',
    'UNDERSTAND',
    'WATER',
    'WELCOME',
    'WORK',
    'YESTERDAY',
  ];

  /// Candidate completions. A token that already matches an entry exactly is
  /// left alone; the prefix rule in [suggestionFor] handles the rest.
  final List<String> words;

  static const int _minimumTokenLength = 3;

  /// The first unambiguous correction in [text], or null.
  ///
  /// The leftmost token wins so the UI shows one suggestion at a time. A token
  /// with zero or several candidates is skipped, and a later token may still be
  /// suggested.
  CorrectionSuggestion? suggestionFor(String text) {
    if (text.isEmpty) {
      return null;
    }

    for (final match in RegExp(r'[A-Za-z0-9]+').allMatches(text)) {
      final token = match[0]!;
      if (token.length < _minimumTokenLength) {
        continue;
      }
      final upper = token.toUpperCase();
      if (words.contains(upper)) {
        continue;
      }

      String? candidate;
      for (final word in words) {
        if (word.length <= upper.length || !word.startsWith(upper)) {
          continue;
        }
        if (candidate != null) {
          // Two words complete the same token; there is no unambiguous answer.
          candidate = null;
          break;
        }
        candidate = word;
      }
      if (candidate == null) {
        continue;
      }

      return CorrectionSuggestion(
        original: token,
        replacement: token == upper ? candidate : candidate.toLowerCase(),
        start: match.start,
        end: match.end,
      );
    }
    return null;
  }
}
