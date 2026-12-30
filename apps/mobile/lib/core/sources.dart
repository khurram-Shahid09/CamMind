import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'compiler.dart';
import 'detector.dart';
import 'spec.dart';

const phoneId = 'phone';

/// The sample cameras follow the CamMind demo workspace (services/core seed_demo.py).
/// The gate line is moved to the painted edge that people cross in this shorter clip.
const sampleCameras = [
  CameraInfo('home_backdoor', 'Back door', 'Home', [
    Zone('Back door', [Offset(.3, .6), Offset(.8, .6), Offset(.8, 1.001), Offset(.3, 1.001)]),
  ]),
  CameraInfo('school_gate', 'Main gate', 'Green Valley School', [
    Zone('Gate line', [Offset(.24, 0), Offset(.31, .32)], isLine: true),
  ]),
  CameraInfo('workshop_press', 'Press line', 'Workshop', [
    Zone('Press area', [Offset(.15, .35), Offset(.85, .35), Offset(.95, 1.001), Offset(.05, 1.001)]),
  ]),
  CameraInfo('office_reception', 'Reception', 'Workshop', [
    Zone('Shop floor', [Offset(0, .3), Offset(1, .3), Offset(1, 1.001), Offset(0, 1.001)]),
  ]),
];

/// JPEG frames at 10 fps (tool/pack_clips.py).
class SampleClip {
  SampleClip(ByteData data) : _data = data, count = data.getUint32(0, Endian.little);

  static const fps = 10;
  final ByteData _data;
  final int count;

  Uint8List operator [](int i) {
    final body = 4 + 4 * (count + 1);
    final from = _data.getUint32(4 + 4 * i, Endian.little), to = _data.getUint32(8 + 4 * i, Endian.little);
    return _data.buffer.asUint8List(_data.offsetInBytes + body + from, to - from);
  }

  static final _cache = <String, Future<SampleClip>>{};
  static Future<SampleClip> load(String id) =>
      _cache[id] ??= rootBundle.load('assets/clips/$id.bin').then(SampleClip.new);
}

abstract class Source {
  double get aspect; // width / height of the upright picture
  Future<void> start();
  Future<void> stop();

  /// The newest frame, or null if none arrived since the last call.
  Frame? take();

  /// True once after a sample clip starts over.
  bool get rewound;
}

/// A source that shows pictures itself, instead of the camera plugin's preview.
abstract class PictureSource implements Source {
  final frame = ValueNotifierBytes();

  /// What to tell the person while there is no picture, for example "Connecting…".
  final note = ValueNotifier<String?>(null);
}

class ClipSource extends PictureSource {
  ClipSource(this.id, {this.clock = DateTime.now});

  final String id;
  final DateTime Function() clock;
  SampleClip? _clip;
  DateTime? _began;
  Timer? _timer;
  int _index = -1, _taken = -1;
  bool _rewound = false;

  @override
  double aspect = 16 / 9;

  @override
  Future<void> start() async {
    _clip = await SampleClip.load(id);
    _began = clock();
    tick();
    _timer = Timer.periodic(const Duration(milliseconds: 1000 ~/ SampleClip.fps), (_) => tick());
  }

  void tick() {
    final clip = _clip;
    if (clip == null) return;
    final i = clock().difference(_began!).inMilliseconds * SampleClip.fps ~/ 1000 % clip.count;
    if (i == _index) return;
    if (i < _index) _rewound = true;
    _index = i;
    frame.value = clip[i];
  }

  @override
  Future<void> stop() async => _timer?.cancel();

  @override
  Frame? take() {
    if (_index == _taken || _clip == null) return null;
    _taken = _index;
    return Frame.jpeg(_clip![_index], index: _index);
  }

  @override
  bool get rewound {
    final r = _rewound;
    _rewound = false;
    return r;
  }
}

class ValueNotifierBytes {
  final _listeners = <VoidCallback>{};
  Uint8List? _value;
  Uint8List? get value => _value;
  set value(Uint8List? v) {
    _value = v;
    for (final l in _listeners.toList()) {
      l();
    }
  }

  void add(VoidCallback l) => _listeners.add(l);
  void remove(VoidCallback l) => _listeners.remove(l);
}

class PhoneSource implements Source {
  CameraController? controller;
  CameraImage? _latest;

  @override
  double get aspect {
    final c = controller;
    return c == null || !c.value.isInitialized ? 3 / 4 : 1 / c.value.aspectRatio;
  }

  @override
  Future<void> start() async {
    final all = await availableCameras();
    if (all.isEmpty) throw CameraException('none', 'This phone has no camera available.');
    final back = all.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull ?? all.first;
    final c = controller = CameraController(
      back,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.yuv420,
    );
    await c.initialize();
    await c.lockCaptureOrientation(DeviceOrientation.portraitUp);
    await c.startImageStream((image) => _latest = image);
  }

  @override
  Future<void> stop() async {
    final c = controller;
    controller = null;
    _latest = null;
    if (c == null) return;
    if (c.value.isStreamingImages) await c.stopImageStream();
    await c.dispose();
  }

  @override
  Frame? take() {
    final i = _latest, c = controller;
    if (i == null || c == null) return null;
    _latest = null;
    return Frame.yuv({
      'y': i.planes[0].bytes,
      'u': i.planes[1].bytes,
      'v': i.planes[2].bytes,
      'yRow': i.planes[0].bytesPerRow,
      'uvRow': i.planes[1].bytesPerRow,
      'uvStep': i.planes[1].bytesPerPixel ?? 1,
      'width': i.width,
      'height': i.height,
      'rotation': c.description.sensorOrientation,
    });
  }

  @override
  bool get rewound => false;
}
