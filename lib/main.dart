import 'package:material_ui/material_ui.dart';

import 'streaming_page.dart';

void main() {
  runApp(const IpWebcamApp());
}

class IpWebcamApp extends StatelessWidget {
  const IpWebcamApp({super.key});

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF72E0B2);
    return MaterialApp(
      title: 'IP Webcam',
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: accent,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF10151A),
        useMaterial3: true,
      ),
      home: const StreamingPage(),
    );
  }
}
