import 'dart:async';

import 'package:fluttertoast/fluttertoast.dart';
import 'package:material_ui/material_ui.dart';

import '../data/transcript_controller.dart';
import 'camera_signs_panel.dart';
import 'history_sheet.dart';
import 'keyboard_panel.dart';
import 'transcript_card.dart';

/// Which input surface the signs-to-speech screen is showing.
enum SignsToSpeechSurface { keyboard, camera }

/// The shared product screen: transcript, keyboard fallback, camera controls.
///
/// The keyboard is the default surface, so mounting this screen never touches
/// the camera. Choosing [SignsToSpeechSurface.camera] is the explicit action
/// that starts capture, and leaving the screen or backgrounding the app stops
/// it. The screen owns the [SignsToSpeechController] it is given.
class SignsToSpeechScreen extends StatefulWidget {
  const SignsToSpeechScreen({
    super.key,
    required this.controller,
    this.initialSurface = SignsToSpeechSurface.keyboard,
    this.cameraPreview,
    this.showSurfaceSwitch = false,
  });

  final SignsToSpeechController controller;
  final SignsToSpeechSurface initialSurface;

  /// Optional camera preview injected by the sensing merge. Kept as a widget
  /// so this file never imports a camera plugin.
  final Widget? cameraPreview;

  /// When false, retain the keyboard-only production surface. Camera hosts
  /// opt in explicitly; this keeps the legacy second tab unchanged.
  final bool showSurfaceSwitch;

  @override
  State<SignsToSpeechScreen> createState() => _SignsToSpeechScreenState();
}

class _SignsToSpeechScreenState extends State<SignsToSpeechScreen>
    with WidgetsBindingObserver {
  late final TextEditingController _textController;
  late final FocusNode _focusNode;
  late SignsToSpeechSurface _surface;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    _surface = widget.showSurfaceSwitch
        ? widget.initialSurface
        : SignsToSpeechSurface.keyboard;
    _textController = TextEditingController(text: widget.controller.text);
    _focusNode = FocusNode();
    widget.controller.addListener(_onControllerChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant SignsToSpeechScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _syncText();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // MainScaffold hosts both modes in an IndexedStack, which is why the camera
    // must stop when this mode becomes hidden. Visibility.of reports the
    // IndexedStack's selection; on a standalone route it is always true.
    final visible = Visibility.of(context);
    if (visible == _visible) {
      return;
    }
    _visible = visible;
    if (!visible && widget.controller.cameraActive) {
      unawaited(widget.controller.stopCamera());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Capture must not keep running while the app is in the background, and it
    // must not resume without another explicit action.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (widget.controller.cameraActive) {
        unawaited(widget.controller.stopCamera());
      }
    }
  }

  void _onControllerChanged() {
    _syncText();
    if (mounted) {
      setState(() {});
    }
  }

  void _syncText() {
    final text = widget.controller.text;
    if (_textController.text == text) {
      return;
    }
    _textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  Future<void> _selectSurface(SignsToSpeechSurface surface) async {
    if (surface == _surface) {
      return;
    }
    setState(() => _surface = surface);
    if (surface == SignsToSpeechSurface.camera) {
      await widget.controller.startCamera();
    } else {
      await widget.controller.stopCamera();
    }
  }

  Future<void> _speak() async {
    final controller = widget.controller;
    if (controller.speaking) {
      await controller.stopSpeaking();
      return;
    }
    final outcome = await controller.speak();
    if (!mounted) {
      return;
    }
    if (outcome == SpeechOutcome.emptyTranscript) {
      // Preserve the keyboard's original empty-transcript feedback.
      await Fluttertoast.showToast(msg: 'Please enter some text');
    }
  }

  Future<void> _showHistory() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => HistorySheet(controller: widget.controller),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onControllerChanged);
    _textController.dispose();
    _focusNode.dispose();
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;

    // The screen can be hosted straight under a MaterialApp route — the frozen
    // widget anchor does exactly that — where no Scaffold supplies the Material
    // ancestor the transcript TextField requires. MainScaffold already paints a
    // Scaffold, so a transparent Material here changes nothing visually.
    return Material(
      color: Colors.transparent,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            TranscriptCard(
              textController: _textController,
              focusNode: _focusNode,
              onChanged: controller.setText,
              onClear: controller.clear,
              onBackspace: controller.backspace,
              onSpeak: _speak,
              onHistory: _showHistory,
              speaking: controller.speaking,
            ),
            TranscriptSuggestions(
              suggestion: controller.correctionSuggestion,
              boundarySuggested: controller.boundarySuggested,
              speechNotice: controller.speechNotice,
              // The camera panel already shows the engine's unavailable message;
              // repeating it here would read the same failure twice.
              errorMessage: _surface == SignsToSpeechSurface.keyboard
                  ? controller.lastError
                  : null,
              onAcceptCorrection: controller.acceptCorrection,
              onDismissCorrection: controller.dismissCorrection,
              onAddSpace: controller.addSpace,
            ),
            if (widget.showSurfaceSwitch)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<SignsToSpeechSurface>(
                        segments: const [
                          ButtonSegment<SignsToSpeechSurface>(
                            value: SignsToSpeechSurface.keyboard,
                            icon: Icon(Icons.keyboard),
                            label: Text('Keyboard'),
                          ),
                          ButtonSegment<SignsToSpeechSurface>(
                            value: SignsToSpeechSurface.camera,
                            icon: Icon(Icons.camera_alt),
                            label: Text('Camera'),
                          ),
                        ],
                        selected: <SignsToSpeechSurface>{_surface},
                        onSelectionChanged: (selection) {
                          unawaited(_selectSurface(selection.first));
                        },
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: switch (_surface) {
                SignsToSpeechSurface.keyboard => KeyboardPanel(
                  onCharacter: controller.addCharacter,
                  onSpace: controller.addSpace,
                ),
                SignsToSpeechSurface.camera => CameraSignsPanel(
                  controller: controller,
                  preview: widget.cameraPreview,
                ),
              },
            ),
          ],
        ),
      ),
    );
  }
}
