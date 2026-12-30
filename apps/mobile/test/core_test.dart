import 'dart:io';
import 'dart:typed_data';

import 'package:cammind/core/compiler.dart';
import 'package:cammind/core/detector.dart';
import 'package:cammind/core/engine.dart';
import 'package:cammind/core/sources.dart';
import 'package:cammind/core/spec.dart';
import 'package:cammind/core/store.dart';
import 'package:flutter/painting.dart' show Rect;
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

CameraInfo cam(String id) => sampleCameras.firstWhere((c) => c.id == id);
const phone = CameraInfo(phoneId, 'This phone', 'Live camera', []);
Rule rule(String text, CameraInfo c) => compile(text, c, id: 'r').rule!;

/// Runs a whole clip through tracker and rules; returns (seconds, reason).
Future<List<(double, String)>> replay(String id, List<Rule> rules, {int loops = 1}) async {
  final detector = ReplayDetector(Duration.zero)..clip = id;
  final tracker = Tracker(), engine = Engine();
  final frames = {'home_backdoor': 200, 'school_gate': 150, 'workshop_press': 200, 'office_reception': 240}[id]!;
  final start = DateTime(2026, 12, 30, 12);
  final hits = <(double, String)>[];
  for (var i = 0; i < frames * loops; i += 2) {
    if (i > 0 && i % frames == 0) {
      tracker.reset();
      engine.rewind();
    }
    final now = start.add(Duration(milliseconds: i * 100));
    final found = (await detector.detect(Frame.jpeg(Uint8List(0), index: i % frames))).detections;
    for (final h in engine.update(rules, cam(id).zones, tracker.update(found, now), now)) {
      hits.add((i / 10, h.reason));
    }
  }
  return hits;
}

void main() {
  group('compiler', () {
    test('kinds', () {
      expect(rule('Alert me if anyone stands at the back door', cam('home_backdoor')).kind, Kind.presence);
      final dwell = rule('Alert me if anyone stays at the back door for 6 seconds', cam('home_backdoor'));
      expect((dwell.kind, dwell.seconds, dwell.zone), (Kind.dwell, 6.0, 'Back door'));
      final count = rule('Alert me if more than 2 people are on the shop floor', cam('office_reception'));
      expect((count.kind, count.op, count.value), (Kind.count, '>', 2));
      final orMore = rule('Alert me if two or more people are in the press area', cam('workshop_press'));
      expect((orMore.kind, orMore.op, orMore.value), (Kind.count, '>=', 2));
      final gate = rule('Tell security if anyone enters through the gate', cam('school_gate'));
      expect((gate.kind, gate.zone), (Kind.crossing, 'Gate line'));
      final gone = rule('Tell me if my laptop is gone for 5 seconds', phone);
      expect((gone.kind, gone.noun, gone.seconds, gone.zone), (Kind.absence, 'laptop', 5.0, null));
      final empty = rule('Tell me if the room is empty for 20 seconds', phone);
      expect((empty.kind, empty.noun), (Kind.absence, 'person'));
      expect(rule('Tell me if no one is here for one minute', phone).seconds, 60);
      expect(rule('Alert me if anyone waits for more than 10 seconds', phone).kind, Kind.dwell);
    });
    test('hours', () {
      final late = rule('Alert me if a car is at the gate after 10 PM', cam('school_gate')).hours!;
      expect('$late', '22:00 to 06:00');
      expect(late.covers(DateTime(2026, 1, 1, 23)), true);
      expect(late.covers(DateTime(2026, 1, 1, 12)), false);
      expect('${rule('Alert me if anyone is here between 9 am and 5 pm', phone).hours}', '09:00 to 17:00');
    });
    test('refuses what it cannot do', () {
      for (final s in [
        'Tell me when my brother comes home',
        'Flag any worker without a helmet',
        'hello there',
        'steal',
      ]) {
        final c = compile(s, phone, id: 'x');
        expect(c.rule, null, reason: s);
        expect(c.hint, isNotEmpty);
      }
    });
    test('rule survives JSON', () {
      final r = rule('Alert me if a car is at the gate after 10 PM', cam('school_gate'));
      expect(Rule.fromJson(r.toJson()).toJson(), r.toJson());
    });
  });

  group('sample clips with real detector output', () {
    test('back door: one alert for one long stay', () async {
      final hits = await replay('home_backdoor', [
        rule('Alert me if anyone stays at the back door for 6 seconds', cam('home_backdoor')),
      ]);
      expect(hits, hasLength(1), reason: '$hits');
      expect(hits.single.$1, inInclusiveRange(8, 9));
    });
    test('gate: crossing', () async {
      final hits = await replay('school_gate', [
        rule('Tell security if anyone enters through the gate', cam('school_gate')),
      ]);
      expect(hits, hasLength(1), reason: '$hits');
      expect(hits.single.$2, 'A person crossed the gate line, going in');
    });
    test('press: two people at once', () async {
      final hits = await replay('workshop_press', [
        rule('Alert me if 2 or more people are in the press area', cam('workshop_press')),
      ]);
      expect(hits, hasLength(1), reason: '$hits');
    });
    test('reception: more than two, and quiet before that', () async {
      final hits = await replay('office_reception', [
        rule('Alert me if more than 2 people are on the shop floor', cam('office_reception')),
      ]);
      expect(hits, hasLength(1), reason: '$hits');
      expect(hits.single.$1, greaterThan(7));
    });
    test('no false alert: no cat is seen anywhere', () async {
      for (final c in sampleCameras) {
        expect(await replay(c.id, [rule('Alert me if a cat is seen', c)]), isEmpty);
      }
    });
    test('looping does not repeat alerts inside the cooldown', () async {
      final hits = await replay('office_reception', [
        rule('Alert me if more than 2 people are on the shop floor', cam('office_reception')),
      ], loops: 3);
      for (var i = 1; i < hits.length; i++) {
        expect(hits[i].$1 - hits[i - 1].$1, greaterThan(20), reason: '$hits');
      }
    });
  });

  test('absence waits until the object was seen, then fires once', () {
    final e = Engine(), r = rule('Tell me if my laptop is gone for 5 seconds', phone);
    final t0 = DateTime(2026);
    final laptop = Track(1, 'laptop', const Rect.fromLTRB(.4, .4, .6, .6), .9, t0);
    var fired = 0;
    for (var s = 0; s < 60; s++) {
      final seen = s >= 20 && s < 30 ? [laptop] : <Track>[];
      final n = e.update([r], const [], seen, t0.add(Duration(seconds: s))).length;
      if (n > 0) expect(s, 34);
      fired += n;
    }
    expect(fired, 1);
  });

  test('store survives a restart and a damaged file', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = Directory.systemTemp.createTempSync('cammind');
    final a = Store(dir)..load();
    expect(a.rules, hasLength(2));
    a.addRule(rule('Alert me if anyone comes in', phone));
    a.setArea(phoneId, const Rect.fromLTRB(.1, .2, .3, .4));
    a.addAlert(Hit(a.rules.first, 'x', DateTime(2026), []), phone, .75, Uint8List.fromList([1, 2]));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final b = Store(dir)..load();
    expect((b.rules.length, b.alerts.length, b.areas[phoneId]), (3, 1, a.areas[phoneId]));
    expect(b.pictureBytes(b.alerts.first.id), [1, 2]);
    File('${dir.path}/cammind.json').writeAsStringSync('{"rules": [');
    expect((Store(dir)..load()).rules, hasLength(2));
    dir.deleteSync(recursive: true);
  });
}
