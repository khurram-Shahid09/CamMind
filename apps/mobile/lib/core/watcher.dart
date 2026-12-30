import 'package:flutter/foundation.dart';

import 'compiler.dart';
import 'detector.dart';
import 'engine.dart';
import 'sources.dart';
import 'store.dart';

/// Watches one camera: newest frame -> detector -> tracker -> rules -> alert.
class Watcher extends ChangeNotifier {
  Watcher({
    required this.cameraId,
    required this.source,
    required this.detector,
    required this.store,
    this.clock = DateTime.now,
  });

  final String cameraId;
  final Source source;
  final Detector detector;
  final Store store;
  final DateTime Function() clock;
  final _tracker = Tracker();
  final _engine = Engine();

  List<Track> tracks = [];
  Alert? latest;
  DateTime? latestAt;
  int ms = 0;
  bool running = false, ready = false, _closed = false; // ready: the first picture has been checked
  String? error;

  CameraInfo get camera => store.camera(cameraId);

  Future<void> start() async {
    try {
      await source.start();
      if (_closed) return source.stop();
      running = true;
      notifyListeners();
      while (!_closed) {
        if (!await step()) await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    } catch (e) {
      error = '$e';
      running = false;
      if (!_closed) notifyListeners();
    }
  }

  /// One pass. False when there was no new frame.
  Future<bool> step() async {
    if (source.rewound) {
      _tracker.reset();
      _engine.rewind();
    }
    final frame = source.take();
    if (frame == null) return false;
    final now = clock();
    final result = await detector.detect(frame);
    if (_closed) return true;
    ms = result.ms;
    ready = true;
    tracks = _tracker.update(result.detections, now);
    for (final hit in _engine.update(store.rulesFor(cameraId), camera.zones, tracks, now)) {
      final jpeg = await detector.snapshot(frame);
      if (_closed) return true;
      latest = store.addAlert(hit, camera, source.aspect, jpeg);
      latestAt = now;
      detector.notify('${camera.name}: ${hit.reason}', hit.rule.text, jpeg).ignore();
    }
    notifyListeners();
    return true;
  }

  Future<void> close() async {
    _closed = true;
    running = false;
    await source.stop();
  }
}
