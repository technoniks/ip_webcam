import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ip_webcam/camera_frame_encoder.dart';
import 'package:ip_webcam/main.dart';
import 'package:ip_webcam/streaming_widgets.dart';
import 'package:qr_flutter/qr_flutter.dart';

void main() {
  testWidgets('shows the stopped webcam screen', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const IpWebcamApp());

    expect(find.text('IP Webcam'), findsOneWidget);
    expect(find.text('Camera is off'), findsOneWidget);
    expect(find.text('Require access token'), findsNothing);
    expect(find.text('Start streaming'), findsOneWidget);
    expect(find.text('Start streaming to get an address'), findsOneWidget);
    expect(find.byType(QrImageView), findsNothing);
  });

  testWidgets('hides live status and keeps streaming errors visible', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StreamStatusCard(
            isStreaming: true,
            isStarting: false,
            errorMessage: null,
          ),
        ),
      ),
    );

    expect(find.text('Your webcam is live'), findsNothing);
    expect(
      find.text('The stream is available to devices on this Wi-Fi.'),
      findsNothing,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StreamStatusCard(
            isStreaming: true,
            isStarting: false,
            errorMessage: 'Connection lost',
          ),
        ),
      ),
    );

    expect(find.text('Your webcam is live'), findsNothing);
    expect(find.text('Streaming issue'), findsOneWidget);
    expect(find.text('Connection lost'), findsOneWidget);
  });

  testWidgets('shows an adjustable contrast boost control', (tester) async {
    double? changedContrast;
    var wasReset = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: CameraContrastControl(
              value: CameraFrameEncoder.defaultContrast,
              min: CameraFrameEncoder.minContrast,
              max: CameraFrameEncoder.maxContrast,
              enabled: true,
              onChanged: (value) => changedContrast = value,
              onReset: () => wasReset = true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Contrast boost'), findsOneWidget);
    expect(find.text('+15%'), findsOneWidget);
    await tester.drag(
      find.byKey(const ValueKey('contrast-boost-slider')),
      const Offset(80, 0),
    );
    expect(changedContrast, greaterThan(CameraFrameEncoder.defaultContrast));

    await tester.tap(find.byTooltip('Reset contrast boost'));
    expect(wasReset, isTrue);
  });

  testWidgets('shows a QR code when a stream endpoint is available', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StreamAddressCard(
            url: 'http://192.168.1.20:8080/',
            onCopy: null,
          ),
        ),
      ),
    );

    expect(find.byType(QrImageView), findsOneWidget);
    expect(tester.widget<QrImageView>(find.byType(QrImageView)).size, 160);
    expect(tester.getCenter(find.byType(QrImageView)).dx, closeTo(200, 1));
    expect(find.text('Scan to open the live stream'), findsOneWidget);
    expect(find.byTooltip('Enlarge QR code'), findsNothing);

    await tester.tap(find.byType(QrImageView));
    await tester.pumpAndSettle();

    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('Close'), findsNothing);
  });
}
