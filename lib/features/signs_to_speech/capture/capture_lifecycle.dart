import 'dart:async';

import 'package:flutter/widgets.dart';

import '../contracts.dart';

/// Stops capture when the app leaves the foreground.
///
/// The camera belongs to the screen only while the signer can see it: a camera
/// held open behind a paused app keeps the sensor busy and, on phones that show
/// a privacy indicator, leaves the indicator lit. This guard only ever stops;
/// restarting is an explicit user action, so a lifecycle callback can never
/// turn the camera back on by itself.
///
/// Dispose and route pop are handled by [CaptureLifecycleScope]'s own dispose
/// plus the owner disposing the source: a source disposed on route pop releases
/// the camera through its own teardown.
class CaptureLifecycleScope extends StatefulWidget {
  const CaptureLifecycleScope({
    super.key,
    required this.source,
    required this.child,
  });

  /// Usually a `CameraLandmarkSource`. Typed as the contract so this guard also
  /// works with a recorded source in tests.
  final LandmarkSource source;

  final Widget child;

  @override
  State<CaptureLifecycleScope> createState() => _CaptureLifecycleScopeState();
}

class _CaptureLifecycleScopeState extends State<CaptureLifecycleScope>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        // `inactive` is deliberately excluded: it fires for a transient overlay
        // such as the notification shade, and closing the camera there would
        // make the preview flicker while the user is still on the screen.
        unawaited(widget.source.stop());
      case AppLifecycleState.resumed:
      case AppLifecycleState.inactive:
        break;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
