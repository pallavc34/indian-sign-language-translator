/// Versioned runtime behaviour for the signs-to-speech product layer.
///
/// These values are deliberately independent of any model build: retraining or
/// replacing `signs_to_speech_v1.tflite` must not silently change when a sign
/// commits or how long a release window lasts. Bump [signsToSpeechBehaviourVersion]
/// whenever a value here changes so recorded behaviour can be attributed.
library;

/// Identifies the dwell/latch rule set below.
const String signsToSpeechBehaviourVersion = 'dwell-latch-v1';

/// How long a label must stay accepted before it is committed once.
const Duration signsToSpeechDwell = Duration(milliseconds: 300);

/// How long confidence must stay below threshold, or the hand stay absent,
/// before the latched label is released and can commit again.
const Duration signsToSpeechRelease = Duration(milliseconds: 250);

/// Identifies the confidence/quality gate defaults.
const String signsToSpeechGateVersion = 'confidence-gate-v1';

/// Minimum softmax confidence for an accepted classification.
///
/// This is the initial value, not a calibrated one: B selects the shipped
/// threshold on the validation split and records it in the model card. It is
/// intentionally a product-behaviour constant so swapping the model does not
/// change the rejection policy by accident.
const double signsToSpeechMinConfidence = 0.80;

/// Frames kept in the averaged held-pose window. At the 15 fps floor this is
/// roughly 330 ms of pose, long enough to smooth a frame of detector noise and
/// short enough not to smear a sign change.
const int signsToSpeechWindowFrames = 5;

/// Identifies the pause/segmentation rule set.
const String signsToSpeechSegmenterVersion = 'pause-segmenter-v1';

/// Hand-absence duration that may raise a boundary suggestion.
///
/// A suggestion is never inserted automatically: SPACE stays an explicit UI
/// action so a pause in signing cannot invent a word break.
const Duration signsToSpeechPauseBoundary = Duration(milliseconds: 700);

/// Camera mode supports exactly the letters A–Z and digits 1–9. The model has
/// no `0` class, so the UI must say so rather than imply full alphabet coverage.
const String signsToSpeechCameraScope =
    'Camera recognises A–Z and 1–9 only. There is no 0; use the keyboard for '
    'anything else.';
