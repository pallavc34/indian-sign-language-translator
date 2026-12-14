import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../contracts.dart';

/// Production [Tts] backed by `flutter_tts`.
///
/// Availability means "an installed English voice can synthesise without a
/// network". It is deliberately strict: only enumerated English voices are
/// considered, Android cloud voices (`...-network`) never count, and on Android
/// the chosen language must also report itself installed. If any part of that
/// check fails the answer is false, because claiming offline speech without
/// evidence is worse than showing the download hint. The probe is cached after
/// the first call.
final class FlutterTtsAdapter implements Tts {
  FlutterTtsAdapter({FlutterTts? flutterTts})
    : _tts = flutterTts ?? FlutterTts();

  final FlutterTts _tts;
  Future<bool>? _availability;
  bool _disposed = false;

  @override
  Future<bool> isAvailable() {
    if (_disposed) {
      return Future<bool>.value(false);
    }
    return _availability ??= _probe();
  }

  Future<bool> _probe() async {
    try {
      final rawVoices = await _tts.getVoices;
      final englishVoices = <_EnglishVoice>[];
      if (rawVoices is List) {
        for (final raw in rawVoices) {
          if (raw is! Map) {
            continue;
          }
          final locale = (raw['locale'] ?? '').toString();
          final name = (raw['name'] ?? raw['identifier'] ?? '').toString();
          if (!locale.toLowerCase().startsWith('en') || name.isEmpty) {
            continue;
          }
          englishVoices.add(_EnglishVoice(locale: locale, name: name));
        }
      }
      if (englishVoices.isEmpty) {
        return false;
      }

      final localVoices = englishVoices
          .where((voice) => !voice.name.toLowerCase().contains('network'))
          .toList(growable: false);
      if (localVoices.isEmpty) {
        return false;
      }

      final voice = localVoices.first;
      if (defaultTargetPlatform == TargetPlatform.android) {
        final installed = await _tts.isLanguageInstalled(voice.locale);
        if (installed != true) {
          return false;
        }
      }

      try {
        await _tts.setVoice(<String, String>{
          'name': voice.name,
          'locale': voice.locale,
        });
      } catch (error) {
        // A voice entry can be enumerated but refuse selection; the language
        // default may still be local, and setLanguage below is the real check.
        debugPrint('SignsToSpeech: TTS voice selection failed: $error');
      }
      await _tts.setLanguage(voice.locale);
      await _tts.awaitSpeakCompletion(true);
      return true;
    } catch (error) {
      debugPrint('SignsToSpeech: TTS availability probe failed: $error');
      return false;
    }
  }

  @override
  Future<void> speak(String text) async {
    if (!await isAvailable()) {
      throw const SignsToSpeechUnavailable(
        'No installed offline English voice is available.',
      );
    }
    await _tts.speak(text);
  }

  @override
  Future<void> stop() async {
    if (_disposed) {
      return;
    }
    await _tts.stop();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    try {
      await _tts.stop();
    } catch (error) {
      debugPrint('SignsToSpeech: TTS stop during dispose failed: $error');
    }
  }
}

final class _EnglishVoice {
  const _EnglishVoice({required this.locale, required this.name});

  final String locale;
  final String name;
}
