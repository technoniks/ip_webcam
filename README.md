# IP Webcam

Turn your phone into a local-network webcam:

1. Connect the phone and the viewing device to the same Wi-Fi network.
2. Open the app and tap **Start streaming**. Allow camera access and, on
   Android, notifications when prompted.
3. Use the zoom slider or pinch the preview to zoom, then drag the preview to
   reposition the view; tap the preview to focus. The browser stream follows
   the same camera view and rotates as the phone changes orientation. Use the
   camera-switch control on the preview to switch between the back and front
   cameras.
4. Scan the QR code with the other device, or open/copy the stream address in
   its browser. The QR opens the viewer page directly.
5. Use **Rotate left** or **Rotate right** on the browser page to adjust the
   video in 90-degree steps, or choose **Full screen** to enlarge the viewer.
6. Tap **Stop streaming** when finished.

The browser page shows an MJPEG live stream. The stream is served directly from
the phone on port `8080`; video is not uploaded to a cloud service. The stream
address is not password-protected: anyone on the same Wi-Fi who knows the
address can view the camera. Share it only with people you trust. While
streaming, use the **Contrast boost** slider to adjust contrast and edge
enhancement for better detail visibility; reset it to restore the default.

On Android 12 (API 31) and newer, streaming continues when the app is minimized
or the display is off. Android shows an ongoing camera notification while the
stream is active; use **Stop streaming** in the app or the notification to end
it. Start streaming while the app is visible. On iOS, streaming stops when the
app is sent to the background because iOS does not allow this background camera
use. Android uses continuous autofocus in the background; tap-to-focus remains
available on iOS but is not exposed by the Android background camera service.

If port `8080` is already in use, stop the other service and try again. A Wi-Fi
guest network or router client isolation may prevent devices from reaching one
another.
