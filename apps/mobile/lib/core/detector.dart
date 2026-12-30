import 'dart:typed_data';

import 'package:flutter/services.dart';

class Detection {
  const Detection(this.label, this.score, this.box);
  final String label;
  final double score;
  final Rect box; // 0-1 of the upright frame
}

/// One frame: a JPEG (sample clips) or raw YUV planes from the phone's camera.
class Frame {
  Frame.jpeg(this.jpeg, {this.index = 0}) : planes = null;
  Frame.yuv(this.planes) : jpeg = null, index = 0;
  final Uint8List? jpeg;
  final Map<String, Object>? planes;
  final int index;
}

class Result {
  const Result(this.detections, this.ms);
  final List<Detection> detections;
  final int ms;
}

abstract class Detector {
  Future<Result> detect(Frame frame);

  /// An upright JPEG of the frame, saved as evidence.
  Future<Uint8List> snapshot(Frame frame);

  Future<void> notify(String title, String body, Uint8List image);
}

/// D-FINE-S on ONNX Runtime (android/.../Detector.kt). Nothing is sent off the phone.
class PhoneDetector implements Detector {
  static const _channel = MethodChannel('cammind/detector');

  @override
  Future<Result> detect(Frame frame) async {
    final out = (await _channel.invokeMapMethod<String, Object>('detect', _args(frame)))!;
    final v = out['boxes']! as Float32List;
    return Result([
      for (var i = 0; i + 5 < v.length; i += 6)
        Detection(coco[v[i].toInt()], v[i + 1], Rect.fromLTRB(v[i + 2], v[i + 3], v[i + 4], v[i + 5])),
    ], out['ms']! as int);
  }

  @override
  Future<Uint8List> snapshot(Frame frame) async =>
      frame.jpeg ?? (await _channel.invokeMethod<Uint8List>('snapshot', _args(frame)))!;

  @override
  Future<void> notify(String title, String body, Uint8List image) =>
      _channel.invokeMethod('notify', {'title': title, 'body': body, 'image': image});

  static Map<String, Object> _args(Frame f) => f.planes ?? {'jpeg': f.jpeg!};
}

const coco = [
  'person', 'bicycle', 'car', 'motorcycle', 'airplane', 'bus', 'train', 'truck', 'boat', 'traffic light', //
  'fire hydrant', 'stop sign', 'parking meter', 'bench', 'bird', 'cat', 'dog', 'horse', 'sheep', 'cow',
  'elephant', 'bear', 'zebra', 'giraffe', 'backpack', 'umbrella', 'handbag', 'tie', 'suitcase', 'frisbee',
  'skis', 'snowboard', 'sports ball', 'kite', 'baseball bat', 'baseball glove', 'skateboard', 'surfboard',
  'tennis racket', 'bottle', 'wine glass', 'cup', 'fork', 'knife', 'spoon', 'bowl', 'banana', 'apple',
  'sandwich', 'orange', 'broccoli', 'carrot', 'hot dog', 'pizza', 'donut', 'cake', 'chair', 'couch',
  'potted plant', 'bed', 'dining table', 'toilet', 'tv', 'laptop', 'mouse', 'remote', 'keyboard',
  'cell phone', 'microwave', 'oven', 'toaster', 'sink', 'refrigerator', 'book', 'clock', 'vase',
  'scissors', 'teddy bear', 'hair drier', 'toothbrush',
];
