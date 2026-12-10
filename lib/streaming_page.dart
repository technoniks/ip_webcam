import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_background_video_recorder/flutter_background_video_recorder.dart';
import 'package:material_ui/material_ui.dart';

import 'camera_frame_encoder.dart';
import 'mjpeg_server.dart';
import 'streaming_widgets.dart';

class StreamingPage extends StatefulWidget {
  const StreamingPage({super.key});

  @override
  State<StreamingPage> createState() => _StreamingPageState();
}

class _StreamingPageState extends State<StreamingPage>
    with WidgetsBindingObserver {
  static const _frameInterval = Duration(milliseconds: 100);
  static const _resolutionPreset = ResolutionPreset.high;
  static const _minimumZoomLevel = CameraFrameEncoder.minZoomLevel;
  static const _maximumZoomLevel = CameraFrameEncoder.maxZoomLevel;

  final MjpegServer _server = MjpegServer();
  static const _backgroundRecorder = FlutterBackgroundVideoRecorder();
  List<CameraDescription> _availableCameras = const [];
  List<CameraInfo> _backgroundCameras = const [];
  CameraController? _cameraController;
  CameraDescription? _activeCamera;
  CameraInfo? _activeBackgroundCamera;
  RawFrameSession? _backgroundFrameSession;
  CameraLensDirection _selectedLensDirection = CameraLensDirection.back;
  final ValueNotifier<Uint8List?> _previewFrame = ValueNotifier(null);
  String? _streamUrl;
  String? _errorMessage;
  bool _isStarting = false;
  bool _isStreaming = false;
  DateTime _lastEncodedFrame = DateTime.fromMillisecondsSinceEpoch(0);
  CameraFrameEncoder? _frameEncoder;
  StreamSubscription<Uint8List>? _encodedFramesSubscription;
  StreamSubscription<RawFrame>? _backgroundFramesSubscription;
  double _zoomLevel = 1;
  double _zoomAtScaleStart = 1;
  double _panX = 0;
  double _panY = 0;
  double _contrast = CameraFrameEncoder.defaultContrast;
  double _previewAspectRatio = 4 / 3;
  AppLifecycleState? _lifecycleState;

  @override
  void initState() {
    super.initState();
    _lifecycleState = WidgetsBinding.instance.lifecycleState;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    if (!Platform.isAndroid &&
        state != AppLifecycleState.resumed &&
        _isStreaming) {
      unawaited(_stopStreaming());
    }
  }

  Future<void> _startStreaming() async {
    setState(() {
      _isStarting = true;
      _errorMessage = null;
    });

    CameraController? controller;
    try {
      CameraDescription? camera;
      CameraInfo? backgroundCamera;
      if (Platform.isAndroid) {
        _backgroundCameras = await _backgroundRecorder.listCameras();
        backgroundCamera =
            _backgroundCameraForDirection(_selectedLensDirection) ??
            _backgroundCameraForDirection(CameraLensDirection.back) ??
            (_backgroundCameras.isEmpty ? null : _backgroundCameras.first);
        if (backgroundCamera == null) {
          throw StateError('No camera was found on this device.');
        }
      } else {
        _availableCameras = await availableCameras();
        if (_availableCameras.isEmpty) {
          throw StateError('No camera was found on this device.');
        }

        final selectedCamera =
            _cameraForDirection(_selectedLensDirection) ??
            _cameraForDirection(CameraLensDirection.back) ??
            _availableCameras.first;
        camera = selectedCamera;
        controller = CameraController(
          selectedCamera,
          _resolutionPreset,
          enableAudio: false,
          imageFormatGroup: ImageFormatGroup.yuv420,
        );
        await controller.initialize();
      }

      final encoder = await CameraFrameEncoder.start();
      _frameEncoder = encoder;
      _encodedFramesSubscription = encoder.frames.listen(
        _onEncodedFrame,
        onError: (Object error) {
          if (mounted) {
            _setError(error.toString());
          }
        },
      );

      final ipAddress = await _findWifiAddress();
      final streamUri = await _server.start(ipAddress);
      _isStreaming = true;
      if (Platform.isAndroid) {
        final session = await _openBackgroundFrameSession(backgroundCamera!);
        _backgroundFrameSession = session;
        _activeBackgroundCamera = backgroundCamera;
        _selectedLensDirection = _lensDirectionFor(backgroundCamera);
        _backgroundFramesSubscription = session.frames.listen(
          _onBackgroundFrame,
          onError: (Object error) {
            if (mounted && _isStreaming) {
              unawaited(
                _stopStreaming(
                  errorMessage: 'Background camera stopped: $error',
                ),
              );
            }
          },
          onDone: () {
            if (mounted && _isStreaming) {
              unawaited(
                _stopStreaming(
                  errorMessage: 'Background camera stopped unexpectedly.',
                ),
              );
            }
          },
        );
      } else {
        final cameraController = controller!;
        await cameraController.startImageStream((frame) {
          _onCameraImage(
            frame,
            camera!,
            cameraController.value.deviceOrientation,
          );
        });
      }

      if (!mounted) {
        await _cleanUpFailedStart(controller);
        return;
      }

      _cameraController = controller;
      _activeCamera = camera;
      _activeBackgroundCamera = backgroundCamera;
      if (camera != null) {
        _selectedLensDirection = camera.lensDirection;
      }
      setState(() {
        _streamUrl = streamUri.toString();
      });
    } on RecorderException catch (error) {
      await _cleanUpFailedStart(controller);
      if (mounted) {
        _setError(error.message ?? error.code.name);
      }
    } on CameraException catch (error) {
      await _cleanUpFailedStart(controller);
      if (mounted) {
        _setError(error.description ?? error.code);
      }
    } on SocketException catch (error) {
      await _cleanUpFailedStart(controller);
      if (mounted) {
        _setError(error.message);
      }
    } on IsolateSpawnException catch (error) {
      await _cleanUpFailedStart(controller);
      if (mounted) {
        _setError(error.toString());
      }
    } on StateError catch (error) {
      await _cleanUpFailedStart(controller);
      if (mounted) {
        _setError(error.message.toString());
      }
    } finally {
      if (mounted) {
        setState(() {
          _isStarting = false;
        });
      }
    }
  }

  Future<void> _cleanUpFailedStart(CameraController? controller) async {
    _isStreaming = false;
    _activeCamera = null;
    _activeBackgroundCamera = null;
    _zoomLevel = 1;
    _panX = 0;
    _panY = 0;
    _previewFrame.value = null;
    final backgroundFramesSubscription = _backgroundFramesSubscription;
    _backgroundFramesSubscription = null;
    await backgroundFramesSubscription?.cancel();
    final backgroundFrameSession = _backgroundFrameSession;
    _backgroundFrameSession = null;
    await backgroundFrameSession?.close();
    final encoder = _frameEncoder;
    _frameEncoder = null;
    await _encodedFramesSubscription?.cancel();
    _encodedFramesSubscription = null;
    await encoder?.dispose();
    await _server.stop();
    await controller?.dispose();
  }

  Future<RawFrameSession> _openBackgroundFrameSession(CameraInfo camera) {
    return _backgroundRecorder.openFrameSession(
      cameraFacing: camera.position == CameraPosition.front
          ? CameraFacing.frontCamera
          : CameraFacing.rearCamera,
      cameraId: camera.id,
      notificationTitle: 'IP Webcam is streaming',
      notificationText: 'Tap to return to IP Webcam',
      settings: const RawFrameSettings(maxFrameRate: 10),
    );
  }

  void _setError(String message) {
    setState(() {
      _errorMessage = message;
    });
  }

  Future<void> _stopStreaming({String? errorMessage}) async {
    if (!_isStreaming &&
        _cameraController == null &&
        _frameEncoder == null &&
        _backgroundFrameSession == null &&
        !_server.isRunning) {
      return;
    }

    setState(() {
      _isStarting = true;
    });
    _isStreaming = false;
    final encoder = _frameEncoder;
    _frameEncoder = null;
    final encodedFramesSubscription = _encodedFramesSubscription;
    _encodedFramesSubscription = null;
    final controller = _cameraController;
    _cameraController = null;
    _activeCamera = null;
    _activeBackgroundCamera = null;
    _previewFrame.value = null;
    final backgroundFramesSubscription = _backgroundFramesSubscription;
    _backgroundFramesSubscription = null;
    final backgroundFrameSession = _backgroundFrameSession;
    _backgroundFrameSession = null;

    String? stopError;
    try {
      if (controller?.value.isStreamingImages ?? false) {
        await controller!.stopImageStream();
      }
    } on CameraException catch (error) {
      stopError = error.description ?? error.code;
    } finally {
      await controller?.dispose();
      await backgroundFramesSubscription?.cancel();
      try {
        await backgroundFrameSession?.close();
      } on RecorderException catch (error) {
        stopError ??= error.message ?? error.code.name;
      }
      await encodedFramesSubscription?.cancel();
      await encoder?.dispose();
      await _server.stop();
    }

    if (mounted) {
      setState(() {
        _streamUrl = null;
        _errorMessage = stopError ?? errorMessage;
        _isStarting = false;
        _zoomLevel = 1;
        _panX = 0;
        _panY = 0;
      });
    }
  }

  CameraDescription? _cameraForDirection(CameraLensDirection direction) {
    for (final camera in _availableCameras) {
      if (camera.lensDirection == direction) {
        return camera;
      }
    }
    return null;
  }

  CameraInfo? _backgroundCameraForDirection(CameraLensDirection direction) {
    final position = direction == CameraLensDirection.front
        ? CameraPosition.front
        : CameraPosition.rear;
    for (final camera in _backgroundCameras) {
      if (camera.position == position) {
        return camera;
      }
    }
    return null;
  }

  CameraLensDirection _lensDirectionFor(CameraInfo camera) =>
      camera.position == CameraPosition.front
      ? CameraLensDirection.front
      : CameraLensDirection.back;

  bool get _hasFrontAndBackCameras => Platform.isAndroid
      ? _backgroundCameraForDirection(CameraLensDirection.front) != null &&
            _backgroundCameraForDirection(CameraLensDirection.back) != null
      : _cameraForDirection(CameraLensDirection.front) != null &&
            _cameraForDirection(CameraLensDirection.back) != null;

  Future<void> _switchCamera() async {
    if (Platform.isAndroid) {
      await _switchBackgroundCamera();
      return;
    }

    final previousController = _cameraController;
    final activeCamera = _activeCamera;
    if (!_isStreaming ||
        _isStarting ||
        previousController == null ||
        activeCamera == null) {
      return;
    }

    final targetDirection =
        activeCamera.lensDirection == CameraLensDirection.front
        ? CameraLensDirection.back
        : CameraLensDirection.front;
    final targetCamera = _cameraForDirection(targetDirection);
    if (targetCamera == null) {
      return;
    }

    setState(() {
      _isStarting = true;
      _cameraController = null;
    });

    try {
      if (previousController.value.isStreamingImages) {
        await previousController.stopImageStream();
      }
      await previousController.dispose();
      if (!mounted || !_isStreaming) {
        return;
      }

      final nextController = CameraController(
        targetCamera,
        _resolutionPreset,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      _cameraController = nextController;
      await nextController.initialize();
      if (!mounted || !_isStreaming) {
        await nextController.dispose();
        return;
      }

      await nextController.startImageStream((frame) {
        _onCameraImage(
          frame,
          targetCamera,
          nextController.value.deviceOrientation,
        );
      });
      _activeCamera = targetCamera;
      _selectedLensDirection = targetCamera.lensDirection;
      if (mounted && _isStreaming) {
        setState(() {
          _isStarting = false;
          _errorMessage = null;
        });
      }
    } on CameraException catch (error) {
      await previousController.dispose();
      await _stopStreaming();
      if (mounted) {
        _setError(error.description ?? error.code);
      }
    }
  }

  Future<void> _switchBackgroundCamera() async {
    final previousCamera = _activeBackgroundCamera;
    final previousSession = _backgroundFrameSession;
    final previousSubscription = _backgroundFramesSubscription;
    if (!_isStreaming || _isStarting || previousCamera == null) {
      return;
    }

    final targetDirection = previousCamera.position == CameraPosition.front
        ? CameraLensDirection.back
        : CameraLensDirection.front;
    final targetCamera = _backgroundCameraForDirection(targetDirection);
    if (targetCamera == null) {
      return;
    }

    setState(() {
      _isStarting = true;
    });

    try {
      await previousSubscription?.cancel();
      await previousSession?.close();
      _backgroundFramesSubscription = null;
      _backgroundFrameSession = null;

      final nextSession = await _openBackgroundFrameSession(targetCamera);
      if (!mounted || !_isStreaming) {
        await nextSession.close();
        return;
      }

      _backgroundFrameSession = nextSession;
      _activeBackgroundCamera = targetCamera;
      _selectedLensDirection = _lensDirectionFor(targetCamera);
      _backgroundFramesSubscription = nextSession.frames.listen(
        _onBackgroundFrame,
        onError: (Object error) {
          if (mounted && _isStreaming) {
            unawaited(
              _stopStreaming(errorMessage: 'Background camera stopped: $error'),
            );
          }
        },
        onDone: () {
          if (mounted && _isStreaming) {
            unawaited(
              _stopStreaming(
                errorMessage: 'Background camera stopped unexpectedly.',
              ),
            );
          }
        },
      );
      _previewFrame.value = null;
      _previewAspectRatio = 4 / 3;
      setState(() {
        _isStarting = false;
        _errorMessage = null;
      });
    } on RecorderException catch (error) {
      await _stopStreaming(errorMessage: error.message ?? error.code.name);
    }
  }

  void _startViewGesture() {
    _zoomAtScaleStart = _zoomLevel;
  }

  void _updateViewFromGesture(double scale, Offset delta, Size size) {
    if (size.width <= 0 || size.height <= 0) {
      return;
    }

    final zoom = (_zoomAtScaleStart * scale)
        .clamp(_minimumZoomLevel, _maximumZoomLevel)
        .toDouble();
    if (zoom == _minimumZoomLevel) {
      _setView(zoom: zoom, panX: 0, panY: 0);
      return;
    }

    final horizontalRange = (zoom - 1) * size.width / 2;
    final verticalRange = (zoom - 1) * size.height / 2;
    _setView(
      zoom: zoom,
      panX: (_panX - delta.dx / horizontalRange).clamp(-1.0, 1.0).toDouble(),
      panY: (_panY - delta.dy / verticalRange).clamp(-1.0, 1.0).toDouble(),
    );
  }

  void _setView({
    required double zoom,
    required double panX,
    required double panY,
  }) {
    if (zoom == _zoomLevel && panX == _panX && panY == _panY) {
      return;
    }
    setState(() {
      _zoomLevel = zoom;
      _panX = panX;
      _panY = panY;
    });
  }

  void _setZoomLevel(double zoom) {
    final value = zoom.clamp(_minimumZoomLevel, _maximumZoomLevel).toDouble();
    _setView(
      zoom: value,
      panX: value == _minimumZoomLevel ? 0 : _panX,
      panY: value == _minimumZoomLevel ? 0 : _panY,
    );
  }

  void _resetView() {
    _setView(zoom: _minimumZoomLevel, panX: 0, panY: 0);
  }

  void _setContrast(double contrast) {
    final value = contrast
        .clamp(
          CameraFrameEncoder.minContrast,
          CameraFrameEncoder.maxContrast,
        )
        .toDouble();
    if (value == _contrast) {
      return;
    }
    setState(() {
      _contrast = value;
    });
  }

  void _focusAtPreviewPoint(Offset position, Size size) {
    final controller = _cameraController;
    if (controller == null ||
        !_isStreaming ||
        !controller.value.focusPointSupported ||
        size.width <= 0 ||
        size.height <= 0) {
      return;
    }

    final focusPoint = Offset(
      (0.5 +
              (position.dx / size.width - 0.5 + _panX * (_zoomLevel - 1) / 2) /
                  _zoomLevel)
          .clamp(0.0, 1.0)
          .toDouble(),
      (0.5 +
              (position.dy / size.height - 0.5 + _panY * (_zoomLevel - 1) / 2) /
                  _zoomLevel)
          .clamp(0.0, 1.0)
          .toDouble(),
    );
    unawaited(_setFocusPoint(controller, focusPoint));
  }

  Future<void> _setFocusPoint(
    CameraController controller,
    Offset focusPoint,
  ) async {
    try {
      await controller.setFocusMode(FocusMode.auto);
      await controller.setFocusPoint(focusPoint);
    } on CameraException catch (error) {
      if (mounted && identical(controller, _cameraController)) {
        _setError(error.description ?? error.code);
      }
    }
  }

  void _onEncodedFrame(Uint8List frame) {
    _server.addFrame(frame);
    if (Platform.isAndroid && _lifecycleState == AppLifecycleState.resumed) {
      _previewFrame.value = frame;
    }
  }

  void _onBackgroundFrame(RawFrame frame) {
    if (_lifecycleState == AppLifecycleState.resumed) {
      final aspectRatio = frame.rotationDegrees % 180 == 0
          ? frame.width / frame.height
          : frame.height / frame.width;
      if ((_previewAspectRatio - aspectRatio).abs() > 0.02 && mounted) {
        setState(() {
          _previewAspectRatio = aspectRatio;
        });
      }
    }

    final now = DateTime.now();
    final encoder = _frameEncoder;
    final needsPreview = _lifecycleState == AppLifecycleState.resumed;
    if (!_isStreaming ||
        encoder == null ||
        (!_server.hasViewers && !needsPreview) ||
        now.difference(_lastEncodedFrame) < _frameInterval) {
      return;
    }
    _lastEncodedFrame = now;

    try {
      encoder.addFrame(
        Yuv420Frame.fromRawFrame(frame),
        zoom: _zoomLevel,
        panX: _panX,
        panY: _panY,
        rotationDegrees: frame.rotationDegrees,
        contrast: _contrast,
      );
    } on UnsupportedError catch (error) {
      _reportFrameError(error);
    }
  }

  void _onCameraImage(
    CameraImage frame,
    CameraDescription camera,
    DeviceOrientation deviceOrientation,
  ) {
    final now = DateTime.now();
    final encoder = _frameEncoder;
    if (!_isStreaming ||
        encoder == null ||
        !_server.hasViewers ||
        now.difference(_lastEncodedFrame) < _frameInterval) {
      return;
    }
    _lastEncodedFrame = now;

    try {
      encoder.addFrame(
        Yuv420Frame.fromCameraImage(frame),
        zoom: _zoomLevel,
        panX: _panX,
        panY: _panY,
        rotationDegrees: _getFrameRotation(camera, deviceOrientation),
        contrast: _contrast,
      );
    } on UnsupportedError catch (error) {
      _reportFrameError(error);
    }
  }

  void _reportFrameError(UnsupportedError error) {
    final message = error.message.toString();
    if (_errorMessage != message && mounted) {
      _setError(message);
    }
  }

  int _getFrameRotation(
    CameraDescription camera,
    DeviceOrientation orientation,
  ) {
    final displayRotationDegrees = switch (orientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final isFrontCamera = camera.lensDirection == CameraLensDirection.front;
    final rotation =
        camera.sensorOrientation +
        (isFrontCamera ? displayRotationDegrees : -displayRotationDegrees);
    return (rotation % 360 + 360) % 360;
  }

  Future<String> _findWifiAddress() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    final wifiInterfaces = interfaces.where((interface) {
      final name = interface.name.toLowerCase();
      return name.contains('wlan') ||
          name.contains('wifi') ||
          name.startsWith('en') ||
          name.contains('eth');
    });

    for (final interface in wifiInterfaces) {
      for (final address in interface.addresses) {
        if (address.type == InternetAddressType.IPv4) {
          return address.address;
        }
      }
    }
    throw StateError('Connect this device to Wi-Fi to start a local stream.');
  }

  Future<void> _copyStreamUrl() async {
    final url = _streamUrl;
    if (url == null) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Stream address copied')));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _isStreaming = false;
    unawaited(_cameraController?.dispose());
    unawaited(_encodedFramesSubscription?.cancel());
    unawaited(_backgroundFramesSubscription?.cancel());
    unawaited(_backgroundFrameSession?.close());
    unawaited(_frameEncoder?.dispose());
    unawaited(_server.stop());
    _previewFrame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _cameraController;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1D302B),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.videocam_rounded,
                    color: Color(0xFF72E0B2),
                  ),
                ),
                const SizedBox(width: 14),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'IP Webcam',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Private video on your local network',
                        style: TextStyle(color: Color(0xFF9AA6B2)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (Platform.isAndroid)
              EncodedCameraPreviewPanel(
                frame: _previewFrame,
                aspectRatio: _previewAspectRatio,
                isStreaming: _isStreaming,
                canSwitchCamera:
                    _isStreaming && !_isStarting && _hasFrontAndBackCameras,
                onSwitchCamera: _switchCamera,
                onGestureStart: _startViewGesture,
                onGestureUpdate: _updateViewFromGesture,
              )
            else
              CameraPreviewPanel(
                controller: controller,
                isStreaming: _isStreaming,
                zoom: _zoomLevel,
                panX: _panX,
                panY: _panY,
                canSwitchCamera:
                    _isStreaming && !_isStarting && _hasFrontAndBackCameras,
                onSwitchCamera: _switchCamera,
                onTapToFocus: _focusAtPreviewPoint,
                onGestureStart: _startViewGesture,
                onGestureUpdate: _updateViewFromGesture,
              ),
            const SizedBox(height: 20),
            if (_isStreaming) ...[
              CameraZoomControl(
                value: _zoomLevel,
                min: _minimumZoomLevel,
                max: _maximumZoomLevel,
                enabled: !_isStarting && _isStreaming,
                onChanged: _setZoomLevel,
                onReset: _resetView,
                showTapToFocus: !Platform.isAndroid,
              ),
              const SizedBox(height: 14),
              CameraContrastControl(
                value: _contrast,
                min: CameraFrameEncoder.minContrast,
                max: CameraFrameEncoder.maxContrast,
                enabled: !_isStarting && _isStreaming,
                onChanged: _setContrast,
                onReset: () =>
                    _setContrast(CameraFrameEncoder.defaultContrast),
              ),
              const SizedBox(height: 14),
            ],
            if (!_isStreaming || _errorMessage != null) ...[
              StreamStatusCard(
                isStreaming: _isStreaming,
                isStarting: _isStarting,
                errorMessage: _errorMessage,
              ),
              const SizedBox(height: 14),
            ],
            StreamAddressCard(
              url: _streamUrl,
              onCopy: _streamUrl == null ? null : _copyStreamUrl,
            ),
            const SizedBox(height: 22),
            StreamActionButton(
              isBusy: _isStarting,
              isStreaming: _isStreaming,
              onPressed: _isStarting
                  ? null
                  : _isStreaming
                  ? _stopStreaming
                  : _startStreaming,
            ),
            const SizedBox(height: 14),
            const StreamPrivacyNotice(),
          ],
        ),
      ),
    );
  }
}
