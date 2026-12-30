import 'dart:convert';
import 'dart:io';

import 'package:cammind/core/detector.dart';
import 'package:flutter/services.dart';

/// Replays boxes the real D-FINE-S model found in a sample clip (tool/pack_clips.py).
/// Every second frame was checked, so an odd frame uses the one before it.
class ReplayDetector implements Detector {
  ReplayDetector(this.delay);
  final Duration delay;
  String clip = '';
  final notices = <String>[];
  final _boxes = <String, List<dynamic>>{};

  @override
  Future<Result> detect(Frame frame) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final all = _boxes[clip] ??= jsonDecode(File('test/boxes/$clip.json').readAsStringSync()) as List;
    double d(dynamic v) => (v as num).toDouble();
    return Result([
      for (final b in all[frame.index & ~1])
        Detection(
          b[0] is String ? b[0] as String : coco[b[0] as int],
          d(b[1]),
          Rect.fromLTRB(d(b[2]), d(b[3]), d(b[4]), d(b[5])),
        ),
    ], 0);
  }

  @override
  Future<Uint8List> snapshot(Frame frame) async => frame.jpeg!;

  @override
  Future<void> notify(String title, String body, Uint8List image) async => notices.add(title);
}
