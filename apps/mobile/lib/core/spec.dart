import 'dart:ui';

/// The rule spec (docs/05-rule-spec.md), cut down to what the phone runs on its own:
/// presence, count, dwell, absence and crossing. Rules that need an AI check stay on the PC version.
enum Kind { presence, count, dwell, absence, crossing }

class Zone {
  const Zone(this.name, this.points, {this.isLine = false});

  final String name;
  final List<Offset> points; // 0-1, so they fit any resolution
  final bool isLine;

  bool contains(Offset p) {
    var inside = false;
    for (var i = 0, j = points.length - 1; i < points.length; j = i++) {
      final a = points[i], b = points[j];
      if ((a.dy > p.dy) != (b.dy > p.dy) && p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) {
        inside = !inside;
      }
    }
    return inside;
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'line': isLine,
    'points': [
      for (final p in points) [p.dx, p.dy],
    ],
  };

  static Zone fromJson(Map<String, dynamic> j) => Zone(j['name'], [
    for (final p in j['points']) Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()),
  ], isLine: j['line']);
}

/// Minutes since midnight; [to] before [from] means overnight.
class Hours {
  const Hours(this.from, this.to);
  final int from, to;

  bool covers(DateTime t) {
    final m = t.hour * 60 + t.minute;
    return from <= to ? m >= from && m < to : m >= from || m < to;
  }

  static String clock(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  @override
  String toString() => '${clock(from)} to ${clock(to)}';
}

class Rule {
  Rule({
    required this.id,
    required this.text,
    required this.cameraId,
    required this.kind,
    required this.classes,
    required this.noun,
    this.zone,
    this.op = '>=',
    this.value = 1,
    this.seconds = 2,
    this.direction = 'any',
    this.hours,
    this.critical = false,
    this.active = true,
    this.cooldown = 30,
  });

  final String id, text, cameraId, noun, op, direction;
  final Kind kind;
  final List<String> classes;
  final String? zone; // null = the whole view
  final int value;
  final double seconds, cooldown;
  final Hours? hours;
  final bool critical;
  bool active;

  String get place => zone == null ? 'in view' : 'at the ${zone!.toLowerCase()}';

  String plural(int n) => n == 1
      ? noun
      : noun == 'person'
      ? 'people'
      : noun.endsWith('s')
      ? '${noun}es'
      : '${noun}s';

  static String span(double s) {
    if (s < 60 || s % 60 != 0) return '${s.round()} seconds';
    final m = (s / 60).round();
    return m == 1 ? '1 minute' : '$m minutes';
  }

  String get condition => switch (kind) {
    Kind.presence => 'Stays there for ${span(seconds)}',
    Kind.dwell => 'Same $noun stays for ${span(seconds)}',
    Kind.absence => 'No $noun seen for ${span(seconds)}',
    Kind.crossing => switch (direction) {
      'in' => 'Crosses the line, going in',
      'out' => 'Crosses the line, going out',
      _ => 'Crosses the line, either way',
    },
    Kind.count =>
      '${switch (op) {
        '>' => 'More than',
        '<' => 'Fewer than',
        _ => 'At least',
      }} $value ${plural(value)} at once',
  };

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'camera': cameraId,
    'kind': kind.name,
    'classes': classes,
    'noun': noun,
    'zone': zone,
    'op': op,
    'value': value,
    'seconds': seconds,
    'direction': direction,
    'hours': hours == null ? null : [hours!.from, hours!.to],
    'critical': critical,
    'active': active,
    'cooldown': cooldown,
  };

  static Rule fromJson(Map<String, dynamic> j) => Rule(
    id: j['id'],
    text: j['text'],
    cameraId: j['camera'],
    kind: Kind.values.byName(j['kind']),
    classes: List<String>.from(j['classes']),
    noun: j['noun'],
    zone: j['zone'],
    op: j['op'],
    value: j['value'],
    seconds: (j['seconds'] as num).toDouble(),
    direction: j['direction'],
    hours: j['hours'] == null ? null : Hours(j['hours'][0], j['hours'][1]),
    critical: j['critical'],
    active: j['active'],
    cooldown: (j['cooldown'] as num).toDouble(),
  );
}
