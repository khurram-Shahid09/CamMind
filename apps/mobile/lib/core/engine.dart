import 'dart:math' as math;
import 'dart:ui';

import 'detector.dart';
import 'spec.dart';

class Track {
  Track(this.id, this.label, this.box, this.score, this.lastSeen);
  final int id;
  final String label;
  Rect box; // 0-1
  double score;
  DateTime lastSeen;

  /// Where feet or wheels touch the ground.
  Offset get foot => box.bottomCenter;
}

/// Links boxes between frames by overlap. Ids are local to one camera and never identities.
class Tracker {
  static const _lostAfter = Duration(milliseconds: 2500);
  final List<Track> _tracks = [];
  int _next = 1;

  void reset() => _tracks.clear();

  List<Track> update(List<Detection> all, DateTime now) {
    final found = _single(all);
    _tracks.removeWhere((t) => now.difference(t.lastSeen) > _lostAfter);
    final pairs = <(double, Track, Detection)>[];
    for (final t in _tracks) {
      for (final d in found) {
        if (d.label != t.label) continue;
        final s = _similarity(t.box, d.box);
        if (s > 0) pairs.add((s, t, d));
      }
    }
    pairs.sort((a, b) => b.$1.compareTo(a.$1));
    final usedTracks = <Track>{}, usedFinds = <Detection>{};
    for (final (_, t, d) in pairs) {
      if (usedTracks.contains(t) || usedFinds.contains(d)) continue;
      usedTracks.add(t);
      usedFinds.add(d);
      t
        ..box = d.box
        ..score = d.score
        ..lastSeen = now;
    }
    for (final d in found) {
      // Weak boxes can continue a track but not start one.
      if (usedFinds.contains(d) || d.score < .5) continue;
      final t = Track(_next++, d.label, d.box, d.score, now);
      _tracks.add(t);
      usedTracks.add(t);
    }
    return usedTracks.toList();
  }

  /// The model sometimes boxes one object twice, which would make a count too high.
  static List<Detection> _single(List<Detection> all) {
    final kept = <Detection>[];
    for (final d in [...all]..sort((a, b) => b.score.compareTo(a.score))) {
      if (!kept.any((k) => k.label == d.label && _iou(k.box, d.box) > .6)) kept.add(d);
    }
    return kept;
  }

  static double _iou(Rect a, Rect b) {
    final i = a.intersect(b);
    if (i.width <= 0 || i.height <= 0) return 0;
    final inter = i.width * i.height;
    return inter / (a.width * a.height + b.width * b.height - inter);
  }

  /// Overlap, or closeness for something that moved a full box width between two slow frames.
  static double _similarity(Rect a, Rect b) {
    final iou = _iou(a, b);
    if (iou > .15) return 1 + iou;
    final reach = .6 * math.max(a.longestSide, b.longestSide);
    final gap = (a.center - b.center).distance;
    final sameSize = a.height / b.height < 1.8 && b.height / a.height < 1.8;
    return gap < reach && sameSize ? 1 - gap / reach : 0;
  }
}

class Hit {
  Hit(this.rule, this.reason, this.at, this.tracks);
  final Rule rule;
  final String reason;
  final DateTime at;
  final List<Track> tracks;
}

class _State {
  DateTime? since, lastSeen, openUntil, coolUntil;
  bool open = false, everSeen = false;
}

/// Deterministic, like services/vision/engine.py: tracks and a time in, hits out.
class Engine {
  final _states = <String, _State>{};
  final _sides = <String, (bool, int)>{};

  /// How long the condition may fail before an open event counts as finished.
  static const _closeAfter = Duration(seconds: 4);

  void reset() {
    _states.clear();
    _sides.clear();
  }

  /// Forget positions but keep cooldowns (a sample clip jumped back to its start).
  void rewind() {
    _sides.clear();
    for (final s in _states.values) {
      s.since = null;
    }
  }

  List<Hit> update(List<Rule> rules, List<Zone> zones, List<Track> tracks, DateTime now) {
    final hits = <Hit>[];
    for (final r in rules) {
      if (!r.active) continue;
      if (r.hours != null && !r.hours!.covers(now)) {
        _states.removeWhere((k, _) => k.startsWith('${r.id}|'));
        continue;
      }
      final zone = zones.where((z) => z.name == r.zone).firstOrNull;
      if (r.zone != null && zone == null) continue;
      final seen = tracks.where((t) => r.classes.contains(t.label)).toList();
      if (r.kind == Kind.crossing) {
        if (zone != null) _crossing(r, zone, seen, now, hits);
        continue;
      }
      final here = zone == null ? seen : seen.where((t) => zone.contains(t.foot)).toList();
      if (r.kind == Kind.dwell) {
        _dwell(r, here, now, hits);
      } else {
        _whole(r, here, now, hits);
      }
    }
    return hits;
  }

  void _whole(Rule r, List<Track> here, DateTime now, List<Hit> hits) {
    final s = _states.putIfAbsent('${r.id}|', _State.new);
    final n = here.length;
    if (r.kind == Kind.absence) {
      if (n > 0) {
        s
          ..lastSeen = now
          ..everSeen = true
          ..open = false;
        return;
      }
      // "My laptop is gone" only makes sense once the laptop has been seen.
      if (!s.everSeen && r.noun != 'person') return;
      s.lastSeen ??= now;
      final empty = now.difference(s.lastSeen!);
      if (!s.open && _secs(empty) >= r.seconds && _cool(s, now)) {
        s
          ..open = true
          ..coolUntil = _after(now, r.cooldown);
        hits.add(Hit(r, 'No ${r.noun} ${r.place} for ${Rule.span(_secs(empty).roundToDouble())}', now, []));
      }
      return;
    }
    final ok = switch (r.kind == Kind.count ? r.op : '>=') {
      '>' => n > r.value,
      '<' => n < r.value,
      _ => n >= r.value,
    };
    if (!ok) {
      if (s.open && s.openUntil != null && now.isAfter(s.openUntil!)) {
        s
          ..open = false
          ..coolUntil = _after(now, r.cooldown);
      }
      // One missed frame does not restart the clock.
      if (s.lastSeen == null || now.difference(s.lastSeen!) > const Duration(milliseconds: 1200)) s.since = null;
      return;
    }
    s
      ..since ??= now
      ..lastSeen = now
      ..openUntil = now.add(_closeAfter);
    if (!s.open && _secs(now.difference(s.since!)) >= r.seconds && _cool(s, now)) {
      s.open = true;
      hits.add(Hit(r, '$n ${r.plural(n)} ${r.place}', now, here));
    }
  }

  void _dwell(Rule r, List<Track> here, DateTime now, List<Hit> hits) {
    for (final t in here) {
      final s = _states.putIfAbsent('${r.id}|${t.id}', _State.new);
      s
        ..since ??= now
        ..lastSeen = now;
      if (!s.open && _secs(now.difference(s.since!)) >= r.seconds) {
        s.open = true;
        hits.add(Hit(r, 'A ${r.noun} stayed ${r.place} for ${Rule.span(r.seconds)}', now, [t]));
      }
    }
    _states.removeWhere(
      (k, s) => k.startsWith('${r.id}|') && now.difference(s.lastSeen ?? now) > const Duration(seconds: 3),
    );
  }

  void _crossing(Rule r, Zone line, List<Track> seen, DateTime now, List<Hit> hits) {
    final a = line.points.first, b = line.points.last;
    for (final t in seen) {
      final p = t.foot;
      final right = (b.dx - a.dx) * (p.dy - a.dy) - (b.dy - a.dy) * (p.dx - a.dx) > 0;
      final key = '${r.id}|${t.id}';
      final (side, waiting) = _sides[key] ?? (right, 0);
      if (right == side) {
        _sides[key] = (side, 0);
        continue;
      }
      // Two frames on the new side, so jitter on the line is not a crossing.
      if (waiting + 1 < 2) {
        _sides[key] = (side, waiting + 1);
        continue;
      }
      _sides[key] = (right, 0);
      // Passing beyond either end of the line is not a crossing.
      final d = b - a, along = ((p.dx - a.dx) * d.dx + (p.dy - a.dy) * d.dy) / d.distanceSquared;
      if (along < -.05 || along > 1.05) continue;
      final way = right ? 'out' : 'in';
      if (r.direction != 'any' && r.direction != way) continue;
      final s = _states.putIfAbsent('${r.id}|', _State.new);
      if (!_cool(s, now)) continue;
      s.coolUntil = _after(now, 5);
      hits.add(Hit(r, 'A ${r.noun} crossed the ${line.name.toLowerCase()}, going $way', now, [t]));
    }
  }

  static bool _cool(_State s, DateTime now) => s.coolUntil == null || !now.isBefore(s.coolUntil!);
  static double _secs(Duration d) => d.inMilliseconds / 1000;
  static DateTime _after(DateTime t, double s) => t.add(Duration(milliseconds: (s * 1000).round()));
}
