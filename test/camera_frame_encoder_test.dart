import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_background_video_recorder/flutter_background_video_recorder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ip_webcam/camera_frame_encoder.dart';

void main() {
  test('adapts background-service YUV planes for the frame encoder', () {
    final frame = RawFrame(
      format: RawFrameFormat.yuv420,
      width: 2,
      height: 2,
      rotationDegrees: 90,
      timestampNs: 123,
      planes: [
        RawFramePlane(
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          bytesPerRow: 2,
          bytesPerPixel: 1,
        ),
        RawFramePlane(
          bytes: Uint8List.fromList([5]),
          bytesPerRow: 1,
          bytesPerPixel: 1,
        ),
        RawFramePlane(
          bytes: Uint8List.fromList([6]),
          bytesPerRow: 1,
          bytesPerPixel: 1,
        ),
      ],
    );

    final converted = Yuv420Frame.fromRawFrame(frame);

    expect(converted.width, 2);
    expect(converted.height, 2);
    expect(converted.y, [1, 2, 3, 4]);
    expect(converted.u, [5]);
    expect(converted.v, [6]);
    expect(converted.yRowStride, 2);
    expect(converted.uPixelStride, 1);
  });

  test('encodes frames on a worker and drops frames while busy', () async {
    final encoder = await CameraFrameEncoder.start();
    final encodedFrame = Completer<Uint8List>();
    final subscription = encoder.frames.listen(encodedFrame.complete);
    final frame = Yuv420Frame(
      width: 2,
      height: 2,
      y: Uint8List.fromList([128, 128, 128, 128]),
      u: Uint8List.fromList([128]),
      v: Uint8List.fromList([128]),
      yRowStride: 2,
      uRowStride: 1,
      vRowStride: 1,
      uPixelStride: 1,
      vPixelStride: 1,
    );

    try {
      expect(
        encoder.addFrame(frame, zoom: 1, panX: 0, panY: 0, rotationDegrees: 0),
        isTrue,
      );
      expect(
        encoder.addFrame(frame, zoom: 1, panX: 0, panY: 0, rotationDegrees: 0),
        isFalse,
      );

      final jpeg = await encodedFrame.future.timeout(
        const Duration(seconds: 5),
      );
      expect(jpeg.sublist(0, 2), [0xff, 0xd8]);
      expect(jpeg.sublist(jpeg.length - 2), [0xff, 0xd9]);
    } finally {
      await subscription.cancel();
      await encoder.dispose();
    }
  });

  test('enhances contrast and sharpens edges in streamed frames', () async {
    final encoder = await CameraFrameEncoder.start();
    final encodedFrame = Completer<Uint8List>();
    final subscription = encoder.frames.listen(encodedFrame.complete);
    final width = 16;
    final height = 16;
    final luminance = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        luminance[y * width + x] = y == 7 || y == 8 ? 130 : 110;
      }
    }
    final frame = Yuv420Frame(
      width: width,
      height: height,
      y: luminance,
      u: Uint8List.fromList(List.filled(width * height ~/ 4, 128)),
      v: Uint8List.fromList(List.filled(width * height ~/ 4, 128)),
      yRowStride: width,
      uRowStride: width ~/ 2,
      vRowStride: width ~/ 2,
      uPixelStride: 1,
      vPixelStride: 1,
    );

    try {
      expect(
        encoder.addFrame(frame, zoom: 1, panX: 0, panY: 0, rotationDegrees: 0),
        isTrue,
      );
      final jpeg = await encodedFrame.future.timeout(
        const Duration(seconds: 5),
      );
      final image = img.decodeJpg(jpeg)!;
      final farBackground = image.getPixel(8, 3).r;
      final edgeBackground = image.getPixel(8, 6).r;
      final text = image.getPixel(8, 7).r;

      expect(edgeBackground, lessThan(farBackground - 5));
      expect(text, greaterThan(farBackground + 15));
    } finally {
      await subscription.cancel();
      await encoder.dispose();
    }
  });

  test('uses the requested contrast boost when encoding frames', () async {
    final encoder = await CameraFrameEncoder.start();
    final encodedFrames = <Uint8List>[];
    final firstFrameEncoded = Completer<void>();
    final secondFrameEncoded = Completer<void>();
    final subscription = encoder.frames.listen((jpeg) {
      encodedFrames.add(jpeg);
      if (encodedFrames.length == 1) {
        firstFrameEncoded.complete();
      } else if (encodedFrames.length == 2) {
        secondFrameEncoded.complete();
      }
    });
    const width = 16;
    const height = 16;
    final luminance = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        luminance[y * width + x] = x < width ~/ 2 ? 90 : 170;
      }
    }
    final frame = Yuv420Frame(
      width: width,
      height: height,
      y: luminance,
      u: Uint8List.fromList(List.filled(width * height ~/ 4, 128)),
      v: Uint8List.fromList(List.filled(width * height ~/ 4, 128)),
      yRowStride: width,
      uRowStride: width ~/ 2,
      vRowStride: width ~/ 2,
      uPixelStride: 1,
      vPixelStride: 1,
    );

    try {
      expect(
        encoder.addFrame(
          frame,
          zoom: 1,
          panX: 0,
          panY: 0,
          rotationDegrees: 0,
          contrast: CameraFrameEncoder.minContrast,
        ),
        isTrue,
      );
      await firstFrameEncoded.future.timeout(const Duration(seconds: 5));
      expect(
        encoder.addFrame(
          frame,
          zoom: 1,
          panX: 0,
          panY: 0,
          rotationDegrees: 0,
          contrast: CameraFrameEncoder.maxContrast,
        ),
        isTrue,
      );
      await secondFrameEncoded.future.timeout(const Duration(seconds: 5));

      final lowContrast = img.decodeJpg(encodedFrames[0])!;
      final highContrast = img.decodeJpg(encodedFrames[1])!;
      final lowRange =
          lowContrast.getPixel(12, 8).r - lowContrast.getPixel(3, 8).r;
      final highRange =
          highContrast.getPixel(12, 8).r - highContrast.getPixel(3, 8).r;
      expect(highRange, greaterThan(lowRange + 30));
    } finally {
      await subscription.cancel();
      await encoder.dispose();
    }
  });

  test('crops and pans the encoded frame after zooming', () async {
    final encoder = await CameraFrameEncoder.start();
    final firstFrame = Completer<Uint8List>();
    final secondFrame = Completer<Uint8List>();
    var frameCount = 0;
    final subscription = encoder.frames.listen((jpeg) {
      frameCount++;
      if (frameCount == 1) {
        firstFrame.complete(jpeg);
      } else if (frameCount == 2) {
        secondFrame.complete(jpeg);
      }
    });
    final frame = Yuv420Frame(
      width: 4,
      height: 2,
      y: Uint8List.fromList([40, 80, 160, 220, 40, 80, 160, 220]),
      u: Uint8List.fromList([128, 128]),
      v: Uint8List.fromList([128, 128]),
      yRowStride: 4,
      uRowStride: 2,
      vRowStride: 2,
      uPixelStride: 1,
      vPixelStride: 1,
    );

    try {
      expect(
        encoder.addFrame(frame, zoom: 2, panX: -1, panY: 0, rotationDegrees: 0),
        isTrue,
      );
      final leftJpeg = await firstFrame.future.timeout(
        const Duration(seconds: 5),
      );
      expect(
        encoder.addFrame(frame, zoom: 2, panX: 1, panY: 0, rotationDegrees: 0),
        isTrue,
      );
      final rightJpeg = await secondFrame.future.timeout(
        const Duration(seconds: 5),
      );

      final leftCrop = img.decodeJpg(leftJpeg)!;
      final rightCrop = img.decodeJpg(rightJpeg)!;
      expect(leftCrop.width, 2);
      expect(leftCrop.height, 1);
      expect(rightCrop.width, 2);
      expect(rightCrop.height, 1);
      expect(leftCrop.getPixel(0, 0).r, lessThan(rightCrop.getPixel(0, 0).r));
    } finally {
      await subscription.cancel();
      await encoder.dispose();
    }
  });

  test('applies the current device rotation to each encoded frame', () async {
    final encoder = await CameraFrameEncoder.start();
    final firstFrame = Completer<Uint8List>();
    final secondFrame = Completer<Uint8List>();
    var frameCount = 0;
    final subscription = encoder.frames.listen((jpeg) {
      frameCount++;
      if (frameCount == 1) {
        firstFrame.complete(jpeg);
      } else if (frameCount == 2) {
        secondFrame.complete(jpeg);
      }
    });
    final frame = Yuv420Frame(
      width: 4,
      height: 2,
      y: Uint8List.fromList([128, 128, 128, 128, 128, 128, 128, 128]),
      u: Uint8List.fromList([128, 128]),
      v: Uint8List.fromList([128, 128]),
      yRowStride: 4,
      uRowStride: 2,
      vRowStride: 2,
      uPixelStride: 1,
      vPixelStride: 1,
    );

    try {
      expect(
        encoder.addFrame(frame, zoom: 1, panX: 0, panY: 0, rotationDegrees: 0),
        isTrue,
      );
      final landscapeFrame = await firstFrame.future.timeout(
        const Duration(seconds: 5),
      );
      expect(
        encoder.addFrame(frame, zoom: 1, panX: 0, panY: 0, rotationDegrees: 90),
        isTrue,
      );
      final portraitFrame = await secondFrame.future.timeout(
        const Duration(seconds: 5),
      );

      expect(img.decodeJpg(landscapeFrame)!.width, 4);
      expect(img.decodeJpg(landscapeFrame)!.height, 2);
      expect(img.decodeJpg(portraitFrame)!.width, 2);
      expect(img.decodeJpg(portraitFrame)!.height, 4);
    } finally {
      await subscription.cancel();
      await encoder.dispose();
    }
  });
}
