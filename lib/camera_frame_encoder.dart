import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter_background_video_recorder/flutter_background_video_recorder.dart';
import 'package:image/image.dart' as img;

class CameraFrameEncoder {
  static const minZoomLevel = 1.0;
  static const maxZoomLevel = 4.0;
  static const minContrast = 1.0;
  static const maxContrast = 1.8;
  static const defaultContrast = 1.15;

  CameraFrameEncoder._({
    required this._isolate,
    required this._worker,
    required this._responses,
    required this._responseSubscription,
    required this._errors,
    required this._exits,
  }) {
    _errors.listen(_handleWorkerError);
    _exits.listen(_handleWorkerExit);
  }

  final Isolate _isolate;
  final SendPort _worker;
  final ReceivePort _responses;
  final StreamSubscription<dynamic> _responseSubscription;
  final ReceivePort _errors;
  final ReceivePort _exits;
  final StreamController<Uint8List> _frames =
      StreamController<Uint8List>.broadcast(sync: true);

  bool _isBusy = false;
  bool _isDisposed = false;
  int _requestId = 0;

  Stream<Uint8List> get frames => _frames.stream;

  static Future<CameraFrameEncoder> start() async {
    final responses = ReceivePort();
    final errors = ReceivePort();
    final exits = ReceivePort();
    final workerReady = Completer<SendPort>();
    late CameraFrameEncoder encoder;
    final responseSubscription = responses.listen((message) {
      if (message is SendPort) {
        if (!workerReady.isCompleted) {
          workerReady.complete(message);
        }
      } else {
        encoder._handleWorkerMessage(message);
      }
    });

    try {
      final isolate = await Isolate.spawn<_EncoderWorkerConfig>(
        _runEncoderWorker,
        _EncoderWorkerConfig(responses.sendPort),
        onError: errors.sendPort,
        onExit: exits.sendPort,
      );
      final worker = await workerReady.future;
      encoder = CameraFrameEncoder._(
        isolate: isolate,
        worker: worker,
        responses: responses,
        responseSubscription: responseSubscription,
        errors: errors,
        exits: exits,
      );
      return encoder;
    } on IsolateSpawnException {
      await responseSubscription.cancel();
      responses.close();
      errors.close();
      exits.close();
      rethrow;
    }
  }

  bool addFrame(
    Yuv420Frame frame, {
    required double zoom,
    required double panX,
    required double panY,
    required int rotationDegrees,
    double contrast = defaultContrast,
  }) {
    if (_isDisposed || _isBusy) {
      return false;
    }

    _isBusy = true;
    final requestId = ++_requestId;
    _worker.send([
      requestId,
      frame.width,
      frame.height,
      TransferableTypedData.fromList([frame.y]),
      TransferableTypedData.fromList([frame.u]),
      TransferableTypedData.fromList([frame.v]),
      frame.yRowStride,
      frame.uRowStride,
      frame.vRowStride,
      frame.uPixelStride,
      frame.vPixelStride,
      zoom,
      panX,
      panY,
      rotationDegrees,
      contrast,
    ]);
    return true;
  }

  void _handleWorkerMessage(dynamic message) {
    if (_isDisposed) {
      return;
    }
    if (message is! List<Object?> ||
        message.length != 2 ||
        message[0] != _requestId) {
      _isBusy = false;
      _frames.addError(
        StateError('The camera encoder returned an invalid response.'),
      );
      return;
    }

    _isBusy = false;
    final result = message[1];
    if (result is TransferableTypedData) {
      _frames.add(result.materialize().asUint8List());
    } else if (result is String) {
      _frames.addError(StateError(result));
    } else {
      _frames.addError(
        StateError('The camera encoder returned an invalid frame.'),
      );
    }
  }

  void _handleWorkerError(dynamic message) {
    if (_isDisposed) {
      return;
    }
    _isBusy = false;
    final error = message is List && message.isNotEmpty
        ? message.first
        : message;
    _frames.addError(StateError('Camera frame encoding failed: $error'));
  }

  void _handleWorkerExit(dynamic _) {
    if (!_isDisposed) {
      _isBusy = false;
      _frames.addError(
        StateError('The camera frame encoder stopped unexpectedly.'),
      );
    }
  }

  Future<void> dispose() async {
    if (_isDisposed) {
      return;
    }
    _isDisposed = true;
    _isolate.kill(priority: Isolate.immediate);
    await _responseSubscription.cancel();
    _responses.close();
    _errors.close();
    _exits.close();
    await _frames.close();
  }
}

class Yuv420Frame {
  const Yuv420Frame({
    required this.width,
    required this.height,
    required this.y,
    required this.u,
    required this.v,
    required this.yRowStride,
    required this.uRowStride,
    required this.vRowStride,
    required this.uPixelStride,
    required this.vPixelStride,
  });

  factory Yuv420Frame.fromCameraImage(CameraImage image) {
    if (image.format.group != ImageFormatGroup.yuv420 ||
        image.planes.length < 3) {
      throw UnsupportedError('This camera does not provide YUV 4:2:0 frames.');
    }

    final y = image.planes[0];
    final u = image.planes[1];
    final v = image.planes[2];
    return Yuv420Frame(
      width: image.width,
      height: image.height,
      y: y.bytes,
      u: u.bytes,
      v: v.bytes,
      yRowStride: y.bytesPerRow,
      uRowStride: u.bytesPerRow,
      vRowStride: v.bytesPerRow,
      uPixelStride: u.bytesPerPixel ?? 1,
      vPixelStride: v.bytesPerPixel ?? 1,
    );
  }

  factory Yuv420Frame.fromRawFrame(RawFrame frame) {
    if (frame.format != RawFrameFormat.yuv420 || frame.planes.length < 3) {
      throw UnsupportedError('This camera does not provide YUV 4:2:0 frames.');
    }

    final y = frame.planes[0];
    final u = frame.planes[1];
    final v = frame.planes[2];
    return Yuv420Frame(
      width: frame.width,
      height: frame.height,
      y: y.bytes,
      u: u.bytes,
      v: v.bytes,
      yRowStride: y.bytesPerRow,
      uRowStride: u.bytesPerRow,
      vRowStride: v.bytesPerRow,
      uPixelStride: u.bytesPerPixel,
      vPixelStride: v.bytesPerPixel,
    );
  }

  final int width;
  final int height;
  final Uint8List y;
  final Uint8List u;
  final Uint8List v;
  final int yRowStride;
  final int uRowStride;
  final int vRowStride;
  final int uPixelStride;
  final int vPixelStride;
}

class _EncoderWorkerConfig {
  const _EncoderWorkerConfig(this.mainPort);

  final SendPort mainPort;
}

void _runEncoderWorker(_EncoderWorkerConfig config) {
  final requests = ReceivePort();
  config.mainPort.send(requests.sendPort);
  requests.listen((message) {
    if (message == null) {
      requests.close();
      return;
    }

    final request = message as List<Object?>;
    final requestId = request[0] as int;
    try {
      final frame = Yuv420Frame(
        width: request[1] as int,
        height: request[2] as int,
        y: (request[3] as TransferableTypedData).materialize().asUint8List(),
        u: (request[4] as TransferableTypedData).materialize().asUint8List(),
        v: (request[5] as TransferableTypedData).materialize().asUint8List(),
        yRowStride: request[6] as int,
        uRowStride: request[7] as int,
        vRowStride: request[8] as int,
        uPixelStride: request[9] as int,
        vPixelStride: request[10] as int,
      );
      final jpeg = _encodeYuv420Jpeg(
        frame,
        request[11] as double,
        request[12] as double,
        request[13] as double,
        request[14] as int,
        request[15] as double,
      );
      config.mainPort.send([
        requestId,
        TransferableTypedData.fromList([jpeg]),
      ]);
    } on ArgumentError catch (error) {
      config.mainPort.send([requestId, error.toString()]);
    } on UnsupportedError catch (error) {
      config.mainPort.send([requestId, error.toString()]);
    }
  });
}

Uint8List _encodeYuv420Jpeg(
  Yuv420Frame frame,
  double requestedZoom,
  double panX,
  double panY,
  int rotationDegrees,
  double requestedContrast,
) {
  final rgb = img.Image(
    width: frame.width,
    height: frame.height,
    numChannels: 3,
  );
  for (var y = 0; y < frame.height; y++) {
    final yRow = y * frame.yRowStride;
    final uRow = (y >> 1) * frame.uRowStride;
    final vRow = (y >> 1) * frame.vRowStride;
    for (var x = 0; x < frame.width; x++) {
      final chromaColumn = x >> 1;
      final luminance = frame.y[yRow + x] - 16;
      final blueDifference =
          frame.u[uRow + chromaColumn * frame.uPixelStride] - 128;
      final redDifference =
          frame.v[vRow + chromaColumn * frame.vPixelStride] - 128;
      final adjustedLuminance = luminance < 0 ? 0 : luminance;

      final red = ((298 * adjustedLuminance + 409 * redDifference + 128) >> 8)
          .clamp(0, 255);
      final green =
          ((298 * adjustedLuminance -
                      100 * blueDifference -
                      208 * redDifference +
                      128) >>
                  8)
              .clamp(0, 255);
      final blue = ((298 * adjustedLuminance + 516 * blueDifference + 128) >> 8)
          .clamp(0, 255);
      rgb.setPixelRgb(x, y, red, green, blue);
    }
  }

  final oriented = rotationDegrees == 0
      ? rgb
      : img.copyRotate(rgb, angle: rotationDegrees);
  final zoom = requestedZoom
      .clamp(CameraFrameEncoder.minZoomLevel, CameraFrameEncoder.maxZoomLevel)
      .toDouble();
  final cropWidth = (oriented.width / zoom)
      .round()
      .clamp(1, oriented.width)
      .toInt();
  final cropHeight = (oriented.height / zoom)
      .round()
      .clamp(1, oriented.height)
      .toInt();
  final horizontalRange = oriented.width - cropWidth;
  final verticalRange = oriented.height - cropHeight;
  final left = ((horizontalRange / 2) * (1 + panX.clamp(-1.0, 1.0)))
      .round()
      .clamp(0, horizontalRange)
      .toInt();
  final top = ((verticalRange / 2) * (1 + panY.clamp(-1.0, 1.0)))
      .round()
      .clamp(0, verticalRange)
      .toInt();
  final cropped = img.copyCrop(
    oriented,
    x: left,
    y: top,
    width: cropWidth,
    height: cropHeight,
  );
  img.adjustColor(
    cropped,
    contrast: requestedContrast
        .clamp(
          CameraFrameEncoder.minContrast,
          CameraFrameEncoder.maxContrast,
        )
        .toDouble(),
  );
  img.convolution(
    cropped,
    filter: [0, -1, 0, -1, 5, -1, 0, -1, 0],
    amount: 0.5,
  );
  return img.encodeJpg(cropped, quality: 85, chroma: img.JpegChroma.yuv444);
}
