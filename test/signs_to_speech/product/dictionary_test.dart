import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/data/dictionary.dart';

void main() {
  const dictionary = ConservativeDictionary();

  test('suggests the only completion of an unambiguous token', () {
    final suggestion = dictionary.suggestionFor('HELL');

    expect(suggestion, isNotNull);
    expect(suggestion!.original, 'HELL');
    expect(suggestion.replacement, 'HELLO');
    expect(suggestion.start, 0);
    expect(suggestion.end, 4);
  });

  test('suggests only the token, leaving the rest of the transcript alone', () {
    final suggestion = dictionary.suggestionFor('I SAID HELL');

    expect(suggestion, isNotNull);
    expect(suggestion!.replacement, 'HELLO');
    expect(suggestion.start, 7);
    expect(suggestion.end, 11);
  });

  test('an ambiguous prefix produces no suggestion', () {
    // HEL could be HELP or HELLO; there is no unambiguous answer.
    expect(dictionary.suggestionFor('HEL'), isNull);
    expect(dictionary.suggestionFor('PLEA'), isNotNull); // PLEASE
  });

  test('a complete dictionary word is left alone', () {
    expect(dictionary.suggestionFor('HELLO'), isNull);
    expect(dictionary.suggestionFor('hello world'), isNull);
  });

  test('short tokens are not corrected', () {
    expect(dictionary.suggestionFor('HE'), isNull);
    expect(dictionary.suggestionFor('B'), isNull);
  });

  test('case is preserved in the suggestion', () {
    expect(dictionary.suggestionFor('hell')?.replacement, 'hello');
    expect(dictionary.suggestionFor('Hell')?.replacement, 'hello');
    expect(dictionary.suggestionFor('HELL')?.replacement, 'HELLO');
  });

  test('digits and punctuation are not treated as words', () {
    expect(dictionary.suggestionFor('12345'), isNull);
    expect(dictionary.suggestionFor('HELL!'), isNotNull);
  });

  test('ambiguity is decided by the supplied word list', () {
    const custom = ConservativeDictionary(
      words: <String>['HELLO', 'HELP', 'HELMET'],
    );
    expect(custom.suggestionFor('HEL'), isNull);
    expect(custom.suggestionFor('HELME')?.replacement, 'HELMET');
    expect(custom.suggestionFor('HELP'), isNull);
  });

  test('suggestion keys change with the transcript span', () {
    final first = dictionary.suggestionFor('HELL')!;
    final second = dictionary.suggestionFor('X HELL')!;
    expect(first.key, isNot(second.key));
  });
}
