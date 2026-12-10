import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

class CameraPreviewPanel extends StatelessWidget {
  const CameraPreviewPanel({
    required this.controller,
    required this.isStreaming,
    required this.zoom,
    required this.panX,
    required this.panY,
    required this.canSwitchCamera,
    required this.onSwitchCamera,
    required this.onTapToFocus,
    required this.onGestureStart,
    required this.onGestureUpdate,
    super.key,
  });

  final CameraController? controller;
  final bool isStreaming;
  final double zoom;
  final double panX;
  final double panY;
  final bool canSwitchCamera;
  final VoidCallback onSwitchCamera;
  final void Function(Offset position, Size size) onTapToFocus;
  final VoidCallback onGestureStart;
  final void Function(double scale, Offset delta, Size size) onGestureUpdate;

  @override
  Widget build(BuildContext context) {
    final camera = controller;
    if (camera == null || !camera.value.isInitialized) {
      return _buildPanel(camera, 4 / 3);
    }

    return ValueListenableBuilder<CameraValue>(
      valueListenable: camera,
      builder: (context, value, _) {
        return _buildPanel(camera, _previewAspectRatio(value));
      },
    );
  }

  Widget _buildPanel(CameraController? camera, double previewAspectRatio) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: AspectRatio(
        aspectRatio: previewAspectRatio,
        child: ColoredBox(
          color: const Color(0xFF080B0E),
          child: camera != null && camera.value.isInitialized
              ? LayoutBuilder(
                  builder: (context, constraints) {
                    final size = Size(
                      constraints.maxWidth,
                      constraints.maxHeight,
                    );
                    return ClipRect(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onScaleStart: (_) => onGestureStart(),
                        onScaleUpdate: (details) => onGestureUpdate(
                          details.scale,
                          details.focalPointDelta,
                          size,
                        ),
                        onTapUp: (details) =>
                            onTapToFocus(details.localPosition, size),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Positioned.fill(
                              child: Transform(
                                alignment: Alignment.center,
                                transform: Matrix4.identity()
                                  ..translateByDouble(
                                    -panX * (zoom - 1) * size.width / 2,
                                    -panY * (zoom - 1) * size.height / 2,
                                    0,
                                    1,
                                  )
                                  ..scaleByDouble(zoom, zoom, 1, 1),
                                child: CameraPreview(camera),
                              ),
                            ),
                            Positioned(
                              left: 14,
                              top: 14,
                              child: _LiveBadge(isLive: isStreaming),
                            ),
                            if (canSwitchCamera)
                              Positioned(
                                top: 4,
                                right: 4,
                                child: IconButton.filledTonal(
                                  onPressed: onSwitchCamera,
                                  tooltip: 'Switch camera',
                                  icon: const Icon(Icons.cameraswitch_rounded),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                )
              : const _CameraPlaceholder(),
        ),
      ),
    );
  }

  double _previewAspectRatio(CameraValue value) {
    if (!value.isInitialized) {
      return 4 / 3;
    }

    final orientation = value.isRecordingVideo
        ? value.recordingOrientation!
        : value.previewPauseOrientation ??
              value.lockedCaptureOrientation ??
              value.deviceOrientation;
    final isLandscape =
        orientation == DeviceOrientation.landscapeLeft ||
        orientation == DeviceOrientation.landscapeRight;
    return isLandscape ? value.aspectRatio : 1 / value.aspectRatio;
  }
}

class EncodedCameraPreviewPanel extends StatelessWidget {
  const EncodedCameraPreviewPanel({
    required this.frame,
    required this.aspectRatio,
    required this.isStreaming,
    required this.canSwitchCamera,
    required this.onSwitchCamera,
    required this.onGestureStart,
    required this.onGestureUpdate,
    super.key,
  });

  final ValueListenable<Uint8List?> frame;
  final double aspectRatio;
  final bool isStreaming;
  final bool canSwitchCamera;
  final VoidCallback onSwitchCamera;
  final VoidCallback onGestureStart;
  final void Function(double scale, Offset delta, Size size) onGestureUpdate;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: AspectRatio(
        aspectRatio: aspectRatio,
        child: ColoredBox(
          color: const Color(0xFF080B0E),
          child: ValueListenableBuilder<Uint8List?>(
            valueListenable: frame,
            builder: (context, bytes, _) {
              if (bytes == null) {
                return const _CameraPlaceholder();
              }
              return LayoutBuilder(
                builder: (context, constraints) {
                  final size = Size(
                    constraints.maxWidth,
                    constraints.maxHeight,
                  );
                  return ClipRect(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onScaleStart: (_) => onGestureStart(),
                      onScaleUpdate: (details) => onGestureUpdate(
                        details.scale,
                        details.focalPointDelta,
                        size,
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Positioned.fill(
                            child: Image.memory(
                              bytes,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                            ),
                          ),
                          Positioned(
                            left: 14,
                            top: 14,
                            child: _LiveBadge(isLive: isStreaming),
                          ),
                          if (canSwitchCamera)
                            Positioned(
                              top: 4,
                              right: 4,
                              child: IconButton.filledTonal(
                                onPressed: onSwitchCamera,
                                tooltip: 'Switch camera',
                                icon: const Icon(Icons.cameraswitch_rounded),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class CameraZoomControl extends StatelessWidget {
  const CameraZoomControl({
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.onChanged,
    required this.onReset,
    this.showTapToFocus = true,
    super.key,
  });

  final double value;
  final double min;
  final double max;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final VoidCallback onReset;
  final bool showTapToFocus;

  @override
  Widget build(BuildContext context) {
    return _CardSurface(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 4),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.zoom_in_rounded, color: Color(0xFF72E0B2)),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Zoom',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '${value.toStringAsFixed(1)}x',
                style: const TextStyle(color: Color(0xFF9AA6B2)),
              ),
              IconButton(
                onPressed: enabled ? onReset : null,
                tooltip: 'Reset zoom',
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            onChanged: enabled ? onChanged : null,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: EdgeInsets.only(left: 14, bottom: 8),
              child: Text(
                showTapToFocus
                    ? 'Pinch to zoom · drag to pan · tap to focus'
                    : 'Pinch to zoom · drag to pan',
                style: const TextStyle(color: Color(0xFF9AA6B2), fontSize: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class CameraContrastControl extends StatelessWidget {
  const CameraContrastControl({
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.onChanged,
    required this.onReset,
    super.key,
  });

  final double value;
  final double min;
  final double max;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final boostPercent = ((value - 1) * 100).round();
    return _CardSurface(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 4),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.contrast_rounded, color: Color(0xFF72E0B2)),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Contrast boost',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '+$boostPercent%',
                style: const TextStyle(color: Color(0xFF9AA6B2)),
              ),
              IconButton(
                onPressed: enabled ? onReset : null,
                tooltip: 'Reset contrast boost',
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          Slider(
            key: const ValueKey('contrast-boost-slider'),
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: ((max - min) * 20).round(),
            onChanged: enabled ? onChanged : null,
          ),
        ],
      ),
    );
  }
}

class StreamStatusCard extends StatelessWidget {
  const StreamStatusCard({
    required this.isStreaming,
    required this.isStarting,
    required this.errorMessage,
    super.key,
  });

  final bool isStreaming;
  final bool isStarting;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    if (isStreaming && errorMessage == null) {
      return const SizedBox.shrink();
    }

    final status = errorMessage != null
        ? 'Streaming issue'
        : isStarting
        ? 'Preparing camera and network'
        : isStreaming
        ? 'Your webcam is live'
        : 'Camera is off';
    final detail =
        errorMessage ??
        (isStreaming
            ? 'The stream is available to devices on this Wi-Fi.'
            : 'Start a stream when you are ready to share.');
    return _CardSurface(
      padding: const EdgeInsets.all(15),
      child: Row(
        children: [
          Icon(
            errorMessage != null
                ? Icons.error_outline_rounded
                : isStreaming
                ? Icons.wifi_tethering_rounded
                : Icons.wifi_tethering_off_rounded,
            color: errorMessage != null
                ? const Color(0xFFFF8B83)
                : isStreaming
                ? const Color(0xFF72E0B2)
                : const Color(0xFF9AA6B2),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  status,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 3),
                Text(
                  detail,
                  style: const TextStyle(
                    color: Color(0xFF9AA6B2),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class StreamAddressCard extends StatelessWidget {
  const StreamAddressCard({required this.url, required this.onCopy, super.key});

  final String? url;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'STREAM ADDRESS',
          style: TextStyle(
            color: Color(0xFF9AA6B2),
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.3,
          ),
        ),
        const SizedBox(height: 8),
        _CardSurface(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          child: Row(
            children: [
              const Icon(Icons.link_rounded, color: Color(0xFF72E0B2)),
              const SizedBox(width: 10),
              Expanded(
                child: SelectableText(
                  url ?? 'Start streaming to get an address',
                  style: TextStyle(
                    color: url == null ? const Color(0xFF77838E) : Colors.white,
                    fontSize: 14,
                  ),
                ),
              ),
              IconButton(
                onPressed: onCopy,
                tooltip: 'Copy stream address',
                icon: const Icon(Icons.copy_rounded),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Open this address in a browser connected to the same Wi-Fi.',
          style: TextStyle(color: Color(0xFF9AA6B2), fontSize: 13),
        ),
        if (url != null) ...[
          const SizedBox(height: 14),
          Center(child: _StreamQr(data: url!)),
        ],
      ],
    );
  }
}

class _StreamQr extends StatelessWidget {
  const _StreamQr({required this.data});

  final String data;

  @override
  Widget build(BuildContext context) {
    return _CardSurface(
      child: Column(
        children: [
          _qrImage(160),
          const SizedBox(height: 10),
          const Text(
            'Scan to open the live stream',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF9AA6B2), fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _qrImage(double size) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: QrImageView(
        data: data,
        version: QrVersions.auto,
        size: size,
        backgroundColor: Colors.white,
      ),
    );
  }
}

class StreamActionButton extends StatelessWidget {
  const StreamActionButton({
    required this.isBusy,
    required this.isStreaming,
    required this.onPressed,
    super.key,
  });

  final bool isBusy;
  final bool isStreaming;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onPressed,
      icon: isBusy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(isStreaming ? Icons.stop_rounded : Icons.play_arrow_rounded),
      label: Text(
        isBusy
            ? 'Please wait…'
            : isStreaming
            ? 'Stop streaming'
            : 'Start streaming',
      ),
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        backgroundColor: isStreaming
            ? const Color(0xFF963F46)
            : const Color(0xFF72E0B2),
        foregroundColor: isStreaming ? Colors.white : const Color(0xFF0D1914),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );
  }
}

class StreamPrivacyNotice extends StatelessWidget {
  const StreamPrivacyNotice({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.shield_outlined, size: 18, color: Color(0xFF9AA6B2)),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            'Anyone on the same Wi-Fi who knows the stream address can view '
            'the camera. Share it only with people you trust.',
            style: const TextStyle(
              color: Color(0xFF9AA6B2),
              fontSize: 12,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }
}

class _CardSurface extends StatelessWidget {
  const _CardSurface({required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: const Color(0xFF191F25),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF293139)),
      ),
      child: child,
    );
  }
}

class _CameraPlaceholder extends StatelessWidget {
  const _CameraPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.videocam_off_rounded, size: 42, color: Color(0xFF62707C)),
        SizedBox(height: 12),
        Text('Camera preview will appear here'),
      ],
    );
  }
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge({required this.isLive});

  final bool isLive;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.circle,
              size: 8,
              color: isLive ? const Color(0xFFFF5F61) : Colors.grey,
            ),
            const SizedBox(width: 7),
            Text(
              isLive ? 'LIVE' : 'PREVIEW',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
