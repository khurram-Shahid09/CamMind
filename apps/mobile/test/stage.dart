import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cammind/core/network.dart';
import 'package:cammind/core/sources.dart';
import 'package:cammind/core/store.dart';
import 'package:cammind/main.dart';
import 'package:cammind/screens/watch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// Runs the real app on the PC with a hand-driven clock, so screens can be checked and filmed.
class Stage {
  Stage(this.tester);
  final WidgetTester tester;
  final key = GlobalKey();
  final detector = ReplayDetector(const Duration(milliseconds: 200));
  final touch = ValueNotifier<(Offset, double)?>(null); // where the finger is, and how strongly to draw it
  late final Store store;
  late final Directory _dir;
  late final DateTime _zero;
  ClipSource? source;

  DateTime now() => DateTime(2026, 12, 30, 16, 20).add(tester.binding.clock.now().difference(_zero));

  Future<void> open(Size size, {double pixels = 2, double text = 1, ThemeMode mode = ThemeMode.dark}) async {
    debugDisableShadows = false;
    _zero = tester.binding.clock.now();
    tester.view
      ..physicalSize = size * pixels
      ..devicePixelRatio = pixels;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    _dir = Directory.systemTemp.createTempSync('cammind');
    store = Store(_dir)..load();
    watchClock = now;
    sourceFor = (id, store) {
      // A pretend network camera shows a sample clip.
      final clip = Store.isSample(id)
          ? id
          : id == phoneId
          ? 'phone'
          : 'home_backdoor';
      detector.clip = clip;
      return source = ClipSource(clip, clock: now);
    };
    await tester.runAsync(() async {
      final fonts = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
      for (final f in fonts) {
        final loader = FontLoader(f['family']);
        for (final a in f['fonts']) {
          loader.addFont(rootBundle.load(a['asset']));
        }
        await loader.load();
      }
      for (final c in sampleCameras) {
        await SampleClip.load(c.id);
      }
    });
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: Stack(
          textDirection: TextDirection.ltr,
          children: [
            CamMindApp(store: store, detector: detector, network: FakeNetwork(), mode: mode),
            IgnorePointer(
              child: ValueListenableBuilder(
                valueListenable: touch,
                builder: (_, t, _) => CustomPaint(size: Size.infinite, painter: _Touch(t)),
              ),
            ),
          ],
        ),
      ),
    );
    await settle();
  }

  /// Moves time on and waits until pictures are really decoded.
  Future<void> frame(Duration d) async {
    await tester.pump(d);
    final bytes = source?.frame.value;
    if (bytes != null && !identical(bytes, _decoded)) {
      _decoded = bytes;
      await tester.runAsync(() => precacheImage(MemoryImage(bytes), key.currentContext!));
      await tester.pump();
    }
  }

  Uint8List? _decoded;

  Future<void> settle([Duration total = const Duration(milliseconds: 600)]) async {
    for (var t = Duration.zero; t < total; t += const Duration(milliseconds: 100)) {
      await frame(const Duration(milliseconds: 100));
    }
    await decode();
  }

  Future<void> decode() async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump();
  }

  Future<ui.Image> image([double pixels = 2]) =>
      (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: pixels);

  Future<void> shot(String path) => tester.runAsync(() async {
    final png = await (await image()).toByteData(format: ui.ImageByteFormat.png);
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    debugDisableShadows = true;
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    try {
      _dir.deleteSync(recursive: true);
    } catch (_) {} // Windows may still hold a file for a moment
  }
}

class _Touch extends CustomPainter {
  _Touch(this.t);
  final (Offset, double)? t;
  @override
  void paint(Canvas canvas, Size size) {
    if (t case (final at, final k)?) {
      canvas.drawCircle(at, 22, Paint()..color = Colors.white.withValues(alpha: .38 * k));
      canvas.drawCircle(
        at,
        22,
        Paint()
          ..color = Colors.white.withValues(alpha: .9 * k)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_Touch old) => old.t != t;
}

/// What the screens show while scanning. The real scanning code is tested in network_test.dart.
class FakeNetwork implements Network {
  @override
  Stream<Found> scan(void Function(double progress) progress) async* {
    final all = {
      2: Found('192.168.1.64', 80, Link.onvif, name: 'Front Door', service: Uri.parse('http://192.168.1.64')),
      4: Found('192.168.1.70', 80, Link.onvif, name: 'Car Park', service: Uri.parse('http://192.168.1.70')),
      11: Found('192.168.1.23', 8080, Link.mjpeg),
    };
    for (var i = 1; i <= 16; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      progress(i / 16);
      if (all[i] != null) yield all[i]!;
    }
  }

  @override
  Future<Uri> connect(Found c, String user, String pass) async {
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (pass != 'secret') {
      throw const CameraProblem('The camera did not accept this user name and password.', login: true);
    }
    return withLogin(Uri.parse('rtsp://${c.host}/Streaming/Channels/102'), user, pass);
  }

  @override
  Future<Uri> check(Uri address) async => address;
}
