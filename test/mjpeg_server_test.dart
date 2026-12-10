import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ip_webcam/mjpeg_server.dart';

void main() {
  test('serves the viewer from a plain host and port', () async {
    final server = MjpegServer(port: 0);
    final client = HttpClient();

    try {
      final uri = await server.start('127.0.0.1');
      expect(server.hasViewers, isFalse);
      expect(uri.host, '127.0.0.1');
      expect(uri.port, greaterThan(0));
      expect(uri.queryParameters, isEmpty);

      final request = await client.getUrl(uri);
      final response = await request.close();
      final page = await utf8.decoder.bind(response).join();
      expect(response.statusCode, HttpStatus.ok);
      expect(page, contains('src="/stream"'));
      expect(page, contains('id="rotate-left"'));
      expect(page, contains('id="rotate-right"'));
      expect(page, contains('id="fullscreen"'));
      expect(page, contains('height: 100dvh'));
      expect(
        page,
        contains('bottom: calc(16px + env(safe-area-inset-bottom, 0px))'),
      );
      expect(page, contains('aria-label="Rotate video left"'));
      expect(page, contains('aria-label="Rotate video right"'));
      expect(page, contains('class="enter-fullscreen"'));
      expect(page, contains('button svg[hidden] { display: none; }'));
      expect(page, contains('rotateVideo(-90)'));
      expect(page, contains('rotateVideo(90)'));
      expect(page, contains('viewer.requestFullscreen()'));
    } finally {
      client.close(force: true);
      await server.stop();
    }
  });

  test('serves JPEG frames from the unprotected stream endpoint', () async {
    final server = MjpegServer(port: 0);
    final client = HttpClient();
    StreamSubscription<List<int>>? streamSubscription;

    try {
      final uri = await server.start('127.0.0.1');
      expect(uri.queryParameters, isEmpty);

      final pageRequest = await client.getUrl(uri);
      final pageResponse = await pageRequest.close();
      final page = await utf8.decoder.bind(pageResponse).join();
      expect(pageResponse.statusCode, HttpStatus.ok);
      expect(page, contains('src="/stream"'));

      final streamRequest = await client.getUrl(uri.replace(path: '/stream'));
      final streamResponse = await streamRequest.close();
      expect(server.hasViewers, isTrue);
      expect(streamResponse.statusCode, HttpStatus.ok);
      expect(
        streamResponse.headers.contentType.toString(),
        startsWith('multipart/x-mixed-replace'),
      );

      final receivedFrame = Completer<String>();
      final bytes = BytesBuilder();
      streamSubscription = streamResponse.listen((chunk) {
        bytes.add(chunk);
        final content = ascii.decode(bytes.toBytes(), allowInvalid: true);
        if (content.contains('Content-Length: 4') &&
            !receivedFrame.isCompleted) {
          receivedFrame.complete(content);
        }
      });
      server.addFrame(Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]));

      final content = await receivedFrame.future.timeout(
        const Duration(seconds: 2),
      );
      expect(content, contains('--frame'));
      expect(content, contains('Content-Type: image/jpeg'));
    } finally {
      await streamSubscription?.cancel();
      client.close(force: true);
      await server.stop();
    }
  });
}
