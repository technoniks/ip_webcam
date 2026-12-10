import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

class MjpegServer {
  MjpegServer({this.port = 8080});

  final int port;
  HttpServer? _httpServer;
  StreamController<Uint8List>? _frames;

  bool get isRunning => _httpServer != null;
  bool get hasViewers => _frames?.hasListener ?? false;

  Future<Uri> start(String host) async {
    if (isRunning) {
      throw StateError('The stream server is already running.');
    }

    final server = await HttpServer.bind(
      InternetAddress.anyIPv4,
      port,
      shared: true,
    );
    final frames = StreamController<Uint8List>.broadcast(sync: true);

    _httpServer = server;
    _frames = frames;
    final uri = Uri(scheme: 'http', host: host, port: server.port);
    server.listen((request) {
      unawaited(_handleRequest(request));
    });
    return uri;
  }

  void addFrame(Uint8List jpeg) {
    final frames = _frames;
    if (frames != null && !frames.isClosed) {
      frames.add(jpeg);
    }
  }

  Future<void> stop() async {
    final server = _httpServer;
    final frames = _frames;
    _httpServer = null;
    _frames = null;

    await frames?.close();
    await server?.close(force: true);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    switch (request.uri.path) {
      case '/':
        response.headers
          ..contentType = ContentType.html
          ..set(HttpHeaders.cacheControlHeader, 'no-store');
        response.write(_webPage());
        await response.close();
      case '/stream':
        await _serveStream(response);
      default:
        response.statusCode = HttpStatus.notFound;
        await response.close();
    }
  }

  Future<void> _serveStream(HttpResponse response) async {
    final frames = _frames;
    if (frames == null) {
      response.statusCode = HttpStatus.serviceUnavailable;
      await response.close();
      return;
    }

    response.bufferOutput = false;
    response.headers
      ..set(
        HttpHeaders.contentTypeHeader,
        'multipart/x-mixed-replace; boundary=frame',
      )
      ..set(
        HttpHeaders.cacheControlHeader,
        'no-store, no-cache, must-revalidate',
      )
      ..set(HttpHeaders.connectionHeader, 'close');
    response.write('\r\n');
    await response.flush();

    Uint8List? pendingFrame;
    Completer<void>? frameAvailable;
    var framesClosed = false;
    final subscription = frames.stream.listen(
      (jpeg) {
        pendingFrame = jpeg;
        frameAvailable?.complete();
        frameAvailable = null;
      },
      onDone: () {
        framesClosed = true;
        frameAvailable?.complete();
        frameAvailable = null;
      },
    );

    try {
      while (!framesClosed) {
        if (pendingFrame == null) {
          final available = Completer<void>();
          frameAvailable = available;
          if (pendingFrame == null && !framesClosed) {
            await available.future;
          }
        }
        if (framesClosed) {
          break;
        }
        final jpeg = pendingFrame;
        pendingFrame = null;
        if (jpeg == null) {
          continue;
        }
        response
          ..write('--frame\r\n')
          ..write('Content-Type: image/jpeg\r\n')
          ..write('Content-Length: ${jpeg.length}\r\n\r\n')
          ..add(jpeg)
          ..write('\r\n');
        await response.flush();
      }
      await response.close();
    } on SocketException {
      // Browsers close the connection when a viewer leaves the page.
    } on HttpException {
      // Treat a disconnected viewer as the end of its stream.
    } finally {
      await subscription.cancel();
    }
  }

  String _webPage() => '''
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="color-scheme" content="dark">
  <title>IP Webcam</title>
  <style>
    * { box-sizing: border-box; }
    body {
      margin: 0;
      width: 100%;
      height: 100%;
      min-height: 100vh;
      overflow: hidden;
      background: #10151a;
      color: #f2f5f7;
      font: 16px system-ui, sans-serif;
    }
    main {
      width: 100%;
      height: 100vh;
      height: 100dvh;
    }
    .viewer {
      position: relative;
      width: 100%;
      height: 100vh;
      height: 100dvh;
    }
    .viewer-toolbar {
      position: absolute;
      z-index: 2;
      left: 50%;
      bottom: calc(16px + env(safe-area-inset-bottom, 0px));
      transform: translateX(-50%);
      display: flex;
      gap: 8px;
      padding: 8px;
      border: 1px solid rgba(255, 255, 255, .18);
      border-radius: 999px;
      background: rgba(16, 21, 26, .78);
      backdrop-filter: blur(10px);
    }
    button {
      display: grid;
      width: 48px;
      height: 48px;
      padding: 0;
      place-items: center;
      border: 1px solid #46515b;
      border-radius: 50%;
      background: rgba(32, 40, 48, .92);
      color: #f2f5f7;
      font: inherit;
      cursor: pointer;
      touch-action: manipulation;
    }
    button:focus-visible {
      outline: 2px solid #72e0b2;
      outline-offset: 3px;
    }
    button svg {
      width: 24px;
      height: 24px;
      fill: currentColor;
    }
    button svg[hidden] { display: none; }
    .video-stage {
      position: relative;
      width: 100%;
      height: 100vh;
      height: 100dvh;
      overflow: hidden;
      border-radius: 0;
      background: #080b0e;
    }
    .viewer:fullscreen,
    .viewer.fallback-fullscreen {
      width: 100vw;
      height: 100vh;
      height: 100dvh;
      max-width: none;
      padding: 0;
      background: #10151a;
    }
    .viewer.fallback-fullscreen {
      position: fixed;
      inset: 0;
      z-index: 9999;
    }
    .viewer:fullscreen .video-stage,
    .viewer.fallback-fullscreen .video-stage {
      height: 100%;
      min-height: 0;
    }
    body.viewer-fullscreen {
      overflow: hidden;
    }
    .video-stage img {
      position: absolute;
      top: 50%;
      left: 50%;
      display: block;
      max-width: none;
      max-height: none;
      object-fit: contain;
      transform-origin: center;
    }
  </style>
</head>
<body>
  <main>
    <div class="viewer" id="viewer">
      <div class="viewer-toolbar">
        <button id="rotate-left" type="button" aria-label="Rotate video left">
          <svg viewBox="0 0 24 24" aria-hidden="true">
            <path d="M12 5V1L7 6l5 5V7c3.31 0 6 2.69 6 6a6 6 0 0 1-10.24 4.24l-1.42 1.42A8 8 0 1 0 12 5z"/>
          </svg>
        </button>
        <button id="rotate-right" type="button" aria-label="Rotate video right">
          <svg viewBox="0 0 24 24" aria-hidden="true">
            <path d="M12 5V1l5 5-5 5V7c-3.31 0-6 2.69-6 6a6 6 0 0 0 10.24 4.24l1.42 1.42A8 8 0 1 1 12 5z"/>
          </svg>
        </button>
        <button id="fullscreen" type="button" aria-label="Full screen" title="Full screen">
          <svg class="enter-fullscreen" viewBox="0 0 24 24" aria-hidden="true">
            <path d="M3 9V3h6v2H5v4H3zm0 6h2v4h4v2H3zm18-12h-6v2h4v4h2zm-6 18h6v-6h-2v4h-4z"/>
          </svg>
          <svg class="exit-fullscreen" viewBox="0 0 24 24" aria-hidden="true" hidden>
            <path d="M3 9V3h6v2H5v4H3zm12-6h6v6h-2V5h-4zM3 15h2v4h4v2H3zm18 0h-2v4h-4v2h6z"/>
          </svg>
        </button>
      </div>
      <div class="video-stage" id="video-stage">
        <img
          id="video-stream"
          src="/stream"
          alt="Live webcam stream">
      </div>
    </div>
  </main>
  <script>
    const viewer = document.getElementById('viewer');
    const stream = document.getElementById('video-stream');
    const stage = document.getElementById('video-stage');
    const rotateLeftButton = document.getElementById('rotate-left');
    const rotateRightButton = document.getElementById('rotate-right');
    const fullscreenButton = document.getElementById('fullscreen');
    const enterFullscreenIcon = fullscreenButton.querySelector('.enter-fullscreen');
    const exitFullscreenIcon = fullscreenButton.querySelector('.exit-fullscreen');
    let rotation = 0;
    let fallbackFullscreen = false;

    function fitStream() {
      const sourceWidth = stream.naturalWidth;
      const sourceHeight = stream.naturalHeight;
      const bounds = stage.getBoundingClientRect();
      if (!sourceWidth || !sourceHeight || !bounds.width || !bounds.height) {
        return;
      }

      const swapsAxes = rotation % 180 !== 0;
      const displayWidth = swapsAxes ? sourceHeight : sourceWidth;
      const displayHeight = swapsAxes ? sourceWidth : sourceHeight;
      const scale = Math.min(
        bounds.width / displayWidth,
        bounds.height / displayHeight
      );
      const imageWidth = swapsAxes ? displayHeight : displayWidth;
      const imageHeight = swapsAxes ? displayWidth : displayHeight;
      stream.style.width = (imageWidth * scale) + 'px';
      stream.style.height = (imageHeight * scale) + 'px';
      stream.style.transform =
        'translate(-50%, -50%) rotate(' + rotation + 'deg)';
    }

    function rotateVideo(degrees) {
      rotation = (rotation + degrees + 360) % 360;
      rotateLeftButton.setAttribute(
        'aria-label',
        'Rotate video left. Current rotation: ' + rotation + ' degrees'
      );
      rotateRightButton.setAttribute(
        'aria-label',
        'Rotate video right. Current rotation: ' + rotation + ' degrees'
      );
      fitStream();
    }

    function updateFullscreenButton() {
      const isFullscreen =
        document.fullscreenElement === viewer || fallbackFullscreen;
      const label = isFullscreen ? 'Exit full screen' : 'Full screen';
      fullscreenButton.setAttribute('aria-label', label);
      fullscreenButton.title = label;
      enterFullscreenIcon.hidden = isFullscreen;
      exitFullscreenIcon.hidden = !isFullscreen;
      requestAnimationFrame(fitStream);
    }

    async function toggleFullscreen() {
      if (fallbackFullscreen) {
        fallbackFullscreen = false;
        viewer.classList.remove('fallback-fullscreen');
        document.body.classList.remove('viewer-fullscreen');
        updateFullscreenButton();
        return;
      }

      if (document.fullscreenElement === viewer) {
        await document.exitFullscreen();
        return;
      }

      if (document.fullscreenEnabled && viewer.requestFullscreen) {
        try {
          await viewer.requestFullscreen();
          return;
        } catch (error) {
          console.error('Unable to enter browser fullscreen:', error);
        }
      }

      fallbackFullscreen = true;
      viewer.classList.add('fallback-fullscreen');
      document.body.classList.add('viewer-fullscreen');
      updateFullscreenButton();
    }

    rotateLeftButton.addEventListener('click', () => rotateVideo(-90));
    rotateRightButton.addEventListener('click', () => rotateVideo(90));
    fullscreenButton.addEventListener('click', toggleFullscreen);
    document.addEventListener('fullscreenchange', updateFullscreenButton);
    document.addEventListener('keydown', (event) => {
      if (event.key === 'Escape' && fallbackFullscreen) {
        fallbackFullscreen = false;
        viewer.classList.remove('fallback-fullscreen');
        document.body.classList.remove('viewer-fullscreen');
        updateFullscreenButton();
      }
    });
    window.addEventListener('resize', fitStream);
    stream.addEventListener('load', fitStream);
    setInterval(fitStream, 500);
  </script>
</body>
</html>
''';
}
