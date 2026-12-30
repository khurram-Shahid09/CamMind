import 'dart:async';

import 'package:flutter/services.dart';

import 'detector.dart';
import 'network.dart';
import 'sources.dart';

/// Pictures from a camera on the network, reconnecting by itself when it drops.
/// RTSP is decoded by the phone (Stream.kt); JPEG streams are read here.
class NetSource extends PictureSource {
  NetSource(this.url);
  final Uri url;

  static const _channel = MethodChannel('cammind/detector');
  static const silence = Duration(seconds: 12);

  Uint8List? _new;
  bool _closed = false;
  DateTime _last = DateTime.now();

  @override
  double aspect = 16 / 9;

  @override
  Future<void> start() async => unawaited(_run());

  Future<void> _run() async {
    var tries = 0;
    while (!_closed) {
      note.value = tries == 0 ? 'Connecting…' : 'Connection lost. Trying again…';
      _last = DateTime.now();
      try {
        url.scheme == 'rtsp' ? await _rtsp() : await _web();
      } on CameraProblem catch (e) {
        note.value = e.message;
        if (e.login) return; // a wrong password will not get better by repeating it
      } catch (_) {}
      if (_closed) return;
      tries++;
      await Future<void>.delayed(Duration(seconds: tries.clamp(1, 5)));
    }
  }

  Future<void> _rtsp() async {
    final id = await _channel.invokeMethod<int>('streamStart', {'url': '$url'});
    try {
      while (!_closed) {
        final r = (await _channel.invokeMapMethod<String, Object?>('streamFrame', {'id': id}))!;
        final jpeg = r['jpeg'] as Uint8List?;
        if (jpeg != null) {
          _picture(jpeg);
        } else if (r['error'] != null || DateTime.now().difference(_last) > silence) {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    } finally {
      await _channel.invokeMethod<void>('streamStop', {'id': id});
    }
  }

  Future<void> _web() async {
    final client = webClient(url);
    try {
      final r = await (await client.getUrl(url.replace(userInfo: ''))).close().timeout(silence);
      if (r.statusCode == 401) {
        throw const CameraProblem('The camera did not accept this user name and password.', login: true);
      }
      if (r.statusCode != 200) return;
      final reader = JpegReader();
      await for (final chunk in r.timeout(silence)) {
        if (_closed) return;
        reader.add(chunk).forEach(_picture);
      }
    } finally {
      client.close(force: true);
    }
  }

  void _picture(Uint8List jpeg) {
    if (_closed) return;
    final size = jpegSize(jpeg);
    if (size == null) return;
    aspect = size.$1 / size.$2;
    _last = DateTime.now();
    note.value = null;
    _new = jpeg;
    frame.value = jpeg;
  }

  @override
  Future<void> stop() async => _closed = true;

  @override
  Frame? take() {
    final j = _new;
    _new = null;
    return j == null ? null : Frame.jpeg(j);
  }

  @override
  bool get rewound => false;
}

/// Cuts a multipart (MJPEG) byte stream into pictures.
class JpegReader {
  static const _most = 8 << 20;
  Uint8List _held = Uint8List(0);
  int _searched = 0;

  List<Uint8List> add(List<int> chunk) {
    final b = Uint8List(_held.length + chunk.length)
      ..setAll(0, _held)
      ..setAll(_held.length, chunk);
    final out = <Uint8List>[];
    var from = 0;
    while (true) {
      final start = _find(b, 0xD8, from);
      if (start < 0) {
        from = b.isEmpty ? 0 : b.length - 1;
        _searched = 0;
        break;
      }
      final end = _find(b, 0xD9, start + 2 > _searched ? start + 2 : _searched);
      if (end < 0) {
        from = start;
        _searched = (b.length - start - 1).clamp(0, b.length);
        break;
      }
      out.add(Uint8List.sublistView(b, start, end + 2));
      from = end + 2;
      _searched = 0;
    }
    _held = b.length - from > _most ? Uint8List(0) : Uint8List.fromList(Uint8List.sublistView(b, from));
    if (_held.isEmpty) _searched = 0;
    return out;
  }

  static int _find(Uint8List b, int mark, int from) {
    for (var i = from; i + 1 < b.length; i++) {
      if (b[i] == 0xFF && b[i + 1] == mark) return i;
    }
    return -1;
  }
}

/// Width and height from the JPEG header, or null if it is not a whole JPEG.
(int, int)? jpegSize(Uint8List b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  var i = 2;
  while (i + 9 < b.length) {
    if (b[i] != 0xFF) return null;
    final m = b[i + 1];
    if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) {
      final h = b[i + 5] << 8 | b[i + 6], w = b[i + 7] << 8 | b[i + 8];
      return w > 0 && h > 0 ? (w, h) : null;
    }
    i += 2 + (b[i + 2] << 8 | b[i + 3]);
  }
  return null;
}
