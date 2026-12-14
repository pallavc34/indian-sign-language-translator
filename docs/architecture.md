# System Architecture & Platform Setup

This document details the application entry point, Firebase initialization, UI navigation shell, Material 3 theming, Android/iOS platform configurations, and legacy auxiliary modules.

---

## 1. Application Entry Point & Error Handling

File: [lib/main.dart](../lib/main.dart)

```dart
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
  try {
    await Firebase.initializeApp();
    await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(true);
    FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterError;
  } on FirebaseException catch (error) {
    debugPrint('Crash reporting unavailable: ${error.code}');
  }
}
```

Key architectural behaviors:

1. **Non-blocking startup:** `runApp(const MyApp())` runs immediately after `WidgetsFlutterBinding.ensureInitialized()`, before `Firebase.initializeApp()` completes. The first Flutter frame does not block on Firebase setup.
2. **Graceful degradation without Firebase config:** Because `google-services.json` (Android) and `GoogleService-Info.plist` (iOS) are gitignored and optional for local open-source contributors, `Firebase.initializeApp()` may throw a `FirebaseException`. Catching it explicitly lets the app boot and operate normally without crash reporting.
3. **Global Flutter error hook:** When Firebase is configured, `FlutterError.onError` is routed to `FirebaseCrashlytics.instance.recordFlutterError`, alongside `firebase_analytics` (`^13.1.0`) and `firebase_core` (`^5.2.0`).

---

## 2. Theming & Visual Design System

File: [lib/constants.dart](../lib/constants.dart)

| Token / Property | Value / Implementation | Notes |
| --- | --- | --- |
| `kPrimaryColor` | `Color(0xFFE65100)` | Deep Orange seed color for Material 3 `ColorScheme.fromSeed` |
| `kBackgroundColor` | `Color(0xFFF9F9F9)` | Light mode surface color |
| Typography | `GoogleFonts.outfitTextTheme()` | Applied to both light and dark `ThemeData` |
| Material Version | `useMaterial3: true` | Configured in both `appThemeData` and `darkAppThemeData` |
| Theme Mode | `ThemeMode.system` | Follows OS light/dark appearance (`MyApp` in `lib/main.dart`) |
| Stage Background | `Color(0xffe1e8e6)` | Soft sage-grey background shared across `MainScaffold`, `SaniyaStage`, and the WebView CSS radial gradient |

Note that `MainScaffold` explicitly sets `Scaffold.backgroundColor` to `const Color(0xffe1e8e6)` so the top bar blends seamlessly into the WebView studio backdrop (`#f3f4ee` → `#d4dfdc`).

---

## 3. Navigation Shell & Mode Switching

Files:
- [lib/screens/MainScaffold.dart](../lib/screens/MainScaffold.dart)
- [lib/widgets/ModeSwitch.dart](../lib/widgets/ModeSwitch.dart)

### Dual-Mode `IndexedStack` Shell

Rather than tearing down the 18.93 MB WebGL scene when switching between modes, `MainScaffold` mounts both screens inside an `IndexedStack`:

```
MainScaffold (Scaffold #e1e8e6)
 ├── Top SafeArea Row (MainAxisAlignment.end)
 │    ├── ModeSwitch (value: _speechToSigns)
 │    └── IconButton ('About Saniya' -> AlertDialog + GitHub repo link)
 └── Expanded -> IndexedStack(index: _speechToSigns ? 0 : 1, sizing: StackFit.expand)
      ├── [0] TranslateScreen         (Speech & Text -> 3D Saniya)
      └── [1] SignsToSpeechTranslator (A-Z + Space ISL Keyboard -> TTS)
```

**Why `IndexedStack` matters:** Re-creating `SaniyaStage` on tab switches would require re-initializing the WebView, re-streaming 18.93 MB of Base64-encoded GLB chunks, re-parsing the binary glTF buffer, and recompiling Three.js shaders. `IndexedStack` keeps the WebView alive in memory while `SignsToSpeechTranslator` is active, enabling instant round-trip switching.

### Custom `ModeSwitch` Widget

- **Dimensions:** `78 × 44 px` outer pill (`BorderRadius.circular(999)`), `4 px` inner padding, `34 × 34 px` circular primary-colored thumb.
- **Animation:** `AnimatedContainer` + `AnimatedAlign` (`220 ms`, `Curves.easeOutCubic`) sliding between `Alignment.centerRight` (`Speech to Signs`, `Icons.mic`) and `Alignment.centerLeft` (`Signs to Speech`, `Icons.touch_app`).
- **Accessibility:** Wrapped in `Semantics(toggled: value, label: value ? 'Speech to Signs' : 'Signs to Speech')`.

### About Dialog

Tapping the top-right `Icons.info_outline` button opens an `AlertDialog` titled **Saniya** describing both translation modes and providing a tappable external link (`url_launcher` with `LaunchMode.externalApplication`) to `https://github.com/pallavc34/indian-sign-language-translator`.

---

## 4. Platform Configurations

### Android Configuration

Files:
- [android/app/build.gradle](../android/app/build.gradle)
- [android/settings.gradle](../android/settings.gradle)
- [android/gradle.properties](../android/gradle.properties)
- [android/app/src/main/AndroidManifest.xml](../android/app/src/main/AndroidManifest.xml)
- [android/app/src/main/kotlin/com/andrdoc/signlanguage/MainActivity.kt](../android/app/src/main/kotlin/com/andrdoc/signlanguage/MainActivity.kt)

| Setting | Value | Rationale |
| --- | --- | --- |
| `namespace` / `applicationId` | `com.andrdoc.signlanguage` | Matches Play Store listing |
| `compileSdk` / `minSdk` / `targetSdk` | `36` (inherited) / `24` (pinned) / `36` (inherited) | `minSdk = 24` is pinned in `android/app/build.gradle` because `flutter_litert` 4.x requires API 24; the camera plugin needs 23 |
| Java / Kotlin target | `JavaVersion.VERSION_21` / `JvmTarget.JVM_21` | Aligns with JDK 25 CI setup & AGP 9.5.2 |
| AGP / Kotlin / Google Services | `9.5.2` / `2.4.21` / `4.6.0` | Declared in `android/settings.gradle` |
| Gradle compatibility flags | `android.builtInKotlin=false`, `android.newDsl=false` | Required because `flutter_tts` applies the legacy Kotlin Gradle plugin |
| Gradle JVM heap | `-Xmx4G` | Sufficient memory for AGP 9 + NDK + WebView/Firebase builds |
| Conditional Firebase plugins | `if (file('google-services.json').isFile())` | Allows debug builds without Firebase credentials |
| Release signing | Reads `android/key.properties` | Gitignored (`keyAlias`, `keyPassword`, `storeFile`, `storePassword`) |
| Play Services dependency | `com.google.android.gms:play-services-basement:18.12.1` | Explicitly declared in `android/app/build.gradle` |
| Manifest permissions | `RECORD_AUDIO`, `INTERNET`, `CAMERA` | Microphone capture + Web/Firebase networking + signs-to-speech camera |
| Manifest camera features | `android.hardware.camera` and `android.hardware.camera.any`, both `required="false"` | CameraX declares `camera.any` implicitly required; the app overrides that so the keyboard stays usable and the app installs on camera-less devices |
| Package visibility (`<queries>`) | `android.speech.RecognitionService` | Required on Android 11+ (API 30+) to bind system speech recognition providers |
| Activity flags | `hardwareAccelerated="true"`, `launchMode="singleTop"`, `windowSoftInputMode="adjustResize"` | Hardware acceleration for WebGL 2 WebView; keyboard resize for `TranslateScreen` text field |

### iOS Configuration

Files:
- [ios/Runner/Info.plist](../ios/Runner/Info.plist)
- [ios/Runner/AppDelegate.swift](../ios/Runner/AppDelegate.swift)
- [ios/Podfile](../ios/Podfile)
- [ios/Runner.xcodeproj/project.pbxproj](../ios/Runner.xcodeproj/project.pbxproj)

| Setting | Value | Notes |
| --- | --- | --- |
| `IPHONEOS_DEPLOYMENT_TARGET` | `15.0` | Set across project build configurations |
| `NSCameraUsageDescription` | `"Use the camera to read fingerspelled letters. Camera frames stay on this device and are never uploaded."` | Required by iOS privacy gate for signs-to-speech capture |
| dartcv4 iOS hook | `hooks.user_defines.dartcv4.ios.deployment_target: '15.0'` in `pubspec.yaml` | Must match the Runner target; a dependency cannot supply this for the app |
| `PRODUCT_BUNDLE_IDENTIFIER` | `com.andrdoc.signLanguageTranslator` | Distinct casing from Android `applicationId` |
| `NSMicrophoneUsageDescription` | `"Use the microphone so Saniya can fingerspell what you say."` | Required by iOS privacy gate for audio capture |
| `NSSpeechRecognitionUsageDescription` | `"Convert your speech into words for Saniya to fingerspell."` | Required by Apple `SFSpeechRecognizer` |
| `CADisableMinimumFrameDurationOnPhone` | `true` | Unlocks ProMotion / high-refresh-rate frame delivery |
| `UIStatusBarHidden` / `AppDelegate.swift` | `true` in `Info.plist`, re-enabled (`isStatusBarHidden = false`) at launch | Preserves native launch behavior while keeping runtime status bar visible |
| CocoaPods config | `use_frameworks!`, `use_modular_headers!` | `RunnerTests` target block commented out (2026-09-15) to match Xcode project targets |

---

## 5. Legacy & Placeholder Modules

Several files remain in `lib/` from earlier iterations or scaffolding and are **not mounted** by the current `MainScaffold` flow:

| File | Current Role | Status |
| --- | --- | --- |
| [lib/screens/SplashScreen.dart](../lib/screens/SplashScreen.dart) | Animated Flutter splash screen (`ScaleTransition` + `FadeTransition` over `images/splash.png`, navigating to `MainScaffold`) | Unused (`MyApp` sets `home: const MainScaffold()` directly) |
| [lib/screens/TranslationDisplayScreen.dart](../lib/screens/TranslationDisplayScreen.dart) | Legacy 2D card slideshow displaying `images/<letter>.png` at `0.5x`–`2.0x` speeds (`1500ms ~/ _speed`) | Replaced by 3D `SaniyaStage` in `TranslateScreen` |
| [lib/widgets/MyImagesWidget.dart](../lib/widgets/MyImagesWidget.dart) | Legacy `GestureDetector` image tile wrapper | Replaced inline in `SignsToSpeechTranslator` |
| [lib/widgets/TextFields.dart](../lib/widgets/TextFields.dart) | Legacy `InkWell` text button | Unused |
| [lib/widgets/BorderLine.dart](../lib/widgets/BorderLine.dart) | 1 px black divider widget | Unused |
| [lib/functions.dart](../lib/functions.dart) | Empty placeholder file (1 line) | Unused |
| `lib/helpers/`, `lib/models/`, `lib/providers/` | Empty directories | Reserved scaffolding |
