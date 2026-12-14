# Device screenshots

This directory is reserved for real screenshots captured by the device
validation pass (`flutter_scan`). Do not add mockups, generated images, or
screenshots containing personal data.

Each image should have a descriptive, stable filename and a nearby caption in
the README or release notes that records the platform, OS, build identifier,
surface, and whether camera/microphone permissions were granted. Coordinate
the final filenames with the capture owner before changing links in the root
README.

Validated historical captures (Android API 35 arm64 emulator, Android 15, app
version 2.1.1 build 9, debug APK; native 1080x1920 PNGs; no camera or microphone
permission was granted):

- `speech-to-signs-ready.png` — Saniya resting in the default Speech to Signs
  surface.
- `speech-to-signs-typed-hello.png` — the “Hello” quick phrase selected with
  the phrase visible in the input field.
- `speech-to-signs-playback.png` — live playback with Saniya signing and the
  stop control visible.
- `signs-to-speech-keyboard.png` — keyboard-only A–Z/SPACE fallback surface;
  Camera/Keyboard switch hidden in production.
- `signs-to-speech-zoom-a.png` — long-press enlargement of the A handshape.
