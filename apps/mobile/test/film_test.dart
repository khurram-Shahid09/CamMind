import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cammind/core/compiler.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'stage.dart';

/// Films the real app for the demo video: demo/mobile/make_video.py runs this with FILM and FFMPEG set.
/// Each scene writes a video and a JSON file (named moments, in seconds).
void main() {
  final out = Platform.environment['FILM'];
  const fps = 30, pixels = 2.5;
  const size = Size(360, 760);

  void scene(String name, Future<void> Function(_Film f) play) {
    testWidgets(
      name,
      (tester) async {
        final s = Stage(tester);
        final ff = (await tester.runAsync(
          () => Process.start(Platform.environment['FFMPEG']!, [
            ...'-y -loglevel error -f rawvideo -pix_fmt rgba -s 900x1900 -r $fps -i - -an'.split(' '),
            ...'-c:v libx264 -preset veryfast -crf 14 -pix_fmt yuv420p'.split(' '),
            '$out/$name.mp4',
          ]),
        ))!;
        ff.stderr.transform(utf8.decoder).listen(stderr.write);
        ff.stdout.drain<void>();
        await s.open(size, pixels: pixels);
        final f = _Film(s, ff, pixels, fps);
        await play(f);
        await tester.runAsync(() async {
          await ff.stdin.close();
          expect(await ff.exitCode, 0);
          File('$out/$name.json').writeAsStringSync(jsonEncode(f.marks));
        });
        await s.close();
      },
      skip: out == null,
      timeout: const Timeout(Duration(minutes: 10)),
    );
  }

  scene('door', (f) async {
    await f.hold(1.6);
    await f.tap(find.text('Back door'));
    f.mark('watch');
    await f.hold(4);
    f.mark('type');
    await f.tap(find.text('New rule'));
    await f.hold(.5);
    await f.type('Alert me if anyone stays at the back door for 6 seconds');
    await f.hold(.4);
    await f.tap(find.text('Check rule'));
    f.mark('understood');
    await f.hold(5);
    await f.tap(find.text('Start watching'));
    f.mark('waiting');
    await f.until(() => f.stage.store.alerts.isNotEmpty);
    f.mark('alert');
    await f.hold(2.2);
    await f.tap(find.text('View'));
    f.mark('proof');
    await f.hold(3.5);
    await f.tap(find.text('Correct'));
    await f.hold(1.5);
    f.mark('end');
  });

  scene('network', (f) async {
    Finder box(String label) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);
    await f.hold(.3);
    f.mark('find');
    await f.tap(find.text('Find cameras'));
    await f.until(() => find.text('3 cameras found').evaluate().isNotEmpty);
    await f.hold(1.2);
    f.mark('connect');
    await f.tap(find.text('Front Door'));
    await f.type('admin', into: box('User name'));
    await f.type('secret', into: box('Password'));
    await f.tap(find.widgetWithText(FilledButton, 'Connect'));
    await f.until(() => find.text('Rules on this camera').evaluate().isNotEmpty);
    await f.hold(3);
    f.mark('rule');
    await f.tap(find.text('Mark area'));
    await f.hold(1);
    await f.tap(find.text('Done'));
    await f.tap(find.text('New rule'));
    await f.type('Alert me if anyone stays in the area for 5 seconds');
    await f.tap(find.text('Check rule'));
    await f.hold(1);
    await f.tap(find.text('Start watching'));
    f.mark('waiting');
    await f.until(() => f.stage.store.alerts.isNotEmpty);
    f.mark('alert');
    await f.hold(3);
    f.mark('end');
  });

  scene('refuse', (f) async {
    await f.tap(find.text('Rules'));
    await f.hold(.6);
    await f.tap(find.text('New rule'));
    await f.hold(.4);
    f.mark('type');
    await f.type('Tell me when my brother comes home');
    await f.tap(find.text('Check rule'));
    f.mark('refused');
    await f.hold(5);
    f.mark('end');
  });

  scene('count', (f) async {
    f.stage.store.addRule(
      compile(
        'Alert me if 2 or more people are in the press area',
        f.stage.store.camera('workshop_press'),
        id: 'press',
      ).rule!,
    );
    await f.hold(.4);
    await f.scroll(400);
    await f.tap(find.text('Reception'));
    f.mark('watch');
    await f.until(() => f.stage.store.alerts.isNotEmpty);
    f.mark('alert');
    await f.hold(4);
    f.mark('end');
  });

  scene('gate', (f) async {
    await f.hold(.3);
    await f.tap(find.text('Main gate'));
    f.mark('watch');
    await f.until(() => f.stage.store.alerts.isNotEmpty);
    f.mark('alert');
    await f.hold(4);
    await f.tap(find.byType(BackButton));
    await f.hold(.4);
    await f.tap(find.text('Alerts'));
    await f.hold(1.5);
    f.mark('end');
  });
}

class _Film {
  _Film(this.stage, this._ff, this._pixels, this.fps);
  final Stage stage;
  final Process _ff;
  final double _pixels;
  final int fps;
  final marks = <String, double>{};
  int _n = 0;

  void mark(String name) => marks[name] = _n / fps;

  Future<void> shoot() async {
    await stage.frame(Duration(microseconds: 1000000 ~/ fps));
    // Thumbnails and alert pictures decode in the background; give them time after each tap.
    if (_fresh > 0 && _fresh-- % 5 == 0) await stage.decode();
    await stage.tester.runAsync(() async {
      final image = await stage.image(_pixels);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      _ff.stdin.add(data!.buffer.asUint8List());
      await _ff.stdin.flush();
    });
    _n++;
  }

  int _fresh = 0;

  Future<void> hold(double seconds) async {
    for (var i = 0; i < seconds * fps; i++) {
      await shoot();
    }
  }

  Future<void> until(bool Function() done, {double most = 30}) async {
    for (var i = 0; !done(); i++) {
      if (i > most * fps) fail('Waited too long');
      await shoot();
    }
  }

  Future<void> tap(Finder f) async {
    final at = stage.tester.getCenter(f);
    for (var i = 1; i <= 8; i++) {
      stage.touch.value = (at, i / 8);
      await shoot();
    }
    final finger = await stage.tester.startGesture(at);
    await hold(.1);
    await finger.up();
    _fresh = 15;
    for (var i = 7; i >= 0; i--) {
      stage.touch.value = i == 0 ? null : (at, i / 8);
      await shoot();
    }
    await hold(.3);
  }

  Future<void> type(String text, {Finder? into}) async {
    for (var i = 1; i <= text.length; i++) {
      await stage.tester.enterText(into ?? find.byType(TextField), text.substring(0, i));
      await shoot();
      if (i % 3 == 0) await shoot();
    }
  }

  Future<void> scroll(double by) async {
    const start = Offset(180, 600);
    final finger = await stage.tester.startGesture(start);
    for (var i = 1; i <= 20; i++) {
      await finger.moveBy(Offset(0, -by / 20));
      stage.touch.value = (start - Offset(0, by * i / 20), 1);
      await shoot();
    }
    stage.touch.value = null;
    await finger.up();
    await hold(.4);
  }
}
