# CamMind for Android

The phone version of CamMind: write a rule in plain English, and the phone's own camera, an IP camera on the
same Wi-Fi, or a sample clip is checked against it. Detection runs on the phone, with no cloud service.
How it works: `docs/mobile/overview.html` (repo root).

| Part | Where |
|---|---|
| Sentence to rule, using word patterns | `lib/core/compiler.dart` |
| Tracking and rules (presence, count, dwell, absence, crossing) | `lib/core/engine.dart` |
| Detector: D-FINE-S on ONNX Runtime | `android/app/src/main/kotlin/.../Detector.kt` |
| Finding IP cameras: ONVIF discovery, port check, login | `lib/core/network.dart` |
| Live pictures from IP cameras: RTSP through Media3, MJPEG in Dart | `lib/core/net_source.dart`, `Stream.kt` |
| Screens | `lib/screens/` |

Left out, compared with the PC version: AI picture checks (helmets), Slack, language-model wording,
several cameras at once, and watching in the background. A rule runs only while its camera is open on screen.

## Build

`assets/model/dfine-s.onnx` is not in git (41 MB). Copy it from `~/.cache/cammind/models/` first.

    flutter test
    flutter build apk --release --target-platform android-arm64,android-arm

- `SHOTS=folder flutter test test/app_test.dart` saves a picture of every screen.
- `tool/pack_clips.py` makes the sample clips and the detector results that the tests replay.
- `demo/mobile/make_video.py` (repo root) makes the demo video.

The APK is signed with the debug key, which is fine for showing it but not for a store.

## Credits

Sample clips: [Intel IoT DevKit sample videos](https://github.com/intel-iot-devkit/sample-videos), CC BY 4.0,
shortened and resized. Detector: D-FINE-S, Apache 2.0. Font: Inter, OFL.
