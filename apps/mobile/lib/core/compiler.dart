import 'spec.dart';

class CameraInfo {
  const CameraInfo(this.id, this.name, this.site, this.zones);
  final String id, name, site;
  final List<Zone> zones;
}

class Compiled {
  Compiled.rule(this.rule, this.assumptions) : problem = null, hint = null;
  Compiled.refused(this.problem, this.hint) : rule = null, assumptions = const [];
  final Rule? rule;
  final List<String> assumptions;
  final String? problem, hint;
}

/// Turns a sentence into a rule without internet, using word patterns.
/// (The PC version uses a language model for this and understands freer wording.)
Compiled compile(String text, CameraInfo camera, {required String id}) {
  final s = _digits(' ${text.toLowerCase().replaceAll(RegExp(r"[^\w\s:'.]"), ' ').replaceAll(RegExp(r'\s+'), ' ')} ');
  bool has(String pattern) => RegExp('\\b(?:$pattern)\\b').hasMatch(s);
  final notes = <String>[];

  if (has(
    r"(?:my|our|his|her) (?:\w+ )?(?:brother|sister|father|mother|son|daughter|wife|husband|friend|boss|uncle|cousin)|recogni[sz]e|face|faces|who is|named|identity",
  )) {
    return Compiled.refused(
      "CamMind doesn't recognise who someone is.",
      'It detects people and objects, not identities. Try "Alert me if anyone comes to the door".',
    );
  }
  if (has(
    r'helmets?|hard ?hats?|vests?|masks?|uniforms?|smok\w*|fire|fight\w*|fall\w*|fell|weapons?|guns?|sleep\w*|asleep|blocked|spills?|steal\w*|running',
  )) {
    return Compiled.refused(
      'This rule needs an AI check on a picture.',
      'That part runs in the CamMind PC version. On the phone, use people, vehicles, animals and common objects.',
    );
  }

  // What to look for
  var classes = <String>[], noun = '';
  for (final (pattern, labels, name) in _things) {
    if (has(pattern)) {
      classes = labels;
      noun = name;
      break;
    }
  }
  if (classes.isEmpty && has(r'empty|nobody|no ?one|unattended')) {
    classes = ['person'];
    noun = 'person';
  }
  if (classes.isEmpty) {
    return Compiled.refused(
      "I couldn't find anything to look for in that sentence.",
      'Name a person, vehicle, animal or object, for example "person", "car", "cat", "laptop" or "bottle".',
    );
  }
  final role = RegExp(
    r'\b(students?|workers?|staff|customers?|visitors?|strangers?|child|children|kids?|guards?|thief|thieves|intruders?|teachers?)\b',
  ).firstMatch(s)?[1];
  if (role != null) notes.add('The camera sees people, not roles, so any person counts as "$role".');

  // Where
  final line = camera.zones.where((z) => z.isLine).firstOrNull;
  final area = camera.zones.where((z) => !z.isLine).firstOrNull;
  String? zone;
  if (area != null &&
      (s.contains(' ${area.name.toLowerCase()}') || has('area|zone|box|marked|door|floor|desk|table|room|shop|here'))) {
    zone = area.name;
    if (!s.contains(' ${area.name.toLowerCase()}')) notes.add('I used the marked area "${area.name}".');
  }

  // How long
  double? seconds;
  final time = RegExp(r'\b(\d+) ?(seconds?|secs?|s|minutes?|mins?|hours?)\b').firstMatch(s);
  if (time != null) {
    final unit = time[2]!;
    seconds =
        double.parse(time[1]!) *
        (unit.startsWith('m')
            ? 60
            : unit.startsWith('h')
            ? 3600
            : 1);
  }

  // Which hours
  Hours? hours;
  final between = RegExp(
    r'\b(?:between|from) (\d{1,2}(?::\d\d)?) ?(am|pm)? (?:and|to|until) (\d{1,2}(?::\d\d)?) ?(am|pm)?',
  ).firstMatch(s);
  final after = RegExp(r'\bafter (\d{1,2}(?::\d\d)?) ?(am|pm)\b').firstMatch(s);
  final before = RegExp(r'\bbefore (\d{1,2}(?::\d\d)?) ?(am|pm)\b').firstMatch(s);
  if (between != null && (between[2] ?? between[4]) != null) {
    hours = Hours(_clock(between[1]!, between[2] ?? between[4]!), _clock(between[3]!, between[4] ?? between[2]!));
  } else if (after != null) {
    hours = Hours(_clock(after[1]!, after[2]!), 6 * 60);
    notes.add('I took "after ${after[1]} ${after[2]!.toUpperCase()}" to mean $hours, every day.');
  } else if (before != null) {
    hours = Hours(0, _clock(before[1]!, before[2]!));
    notes.add('I took "before ${before[1]} ${before[2]!.toUpperCase()}" to mean $hours, every day.');
  } else if (has('at night|night|nights')) {
    hours = const Hours(22 * 60, 6 * 60);
    notes.add('I took "night" to mean $hours, every day.');
  }

  // What must be true
  var kind = Kind.presence, op = '>=', value = 1, direction = 'any';
  final count =
      RegExp(
        r'\b(more than|over|at least|fewer than|less than|under) (\d+)\b(?! ?(?:s|secs?|seconds?|mins?|minutes?|hours?|am|pm)\b)',
      ).firstMatch(s) ??
      RegExp(r'\b(\d+) (or more)\b').firstMatch(s);
  final leaving = has(r'leaves?|leaving|exits?|goes out|going out');
  final entering = has(r'enters?|entering|comes? in|coming in|goes in|walks? in');
  if (count != null) {
    kind = Kind.count;
    final orMore = count[2] == 'or more';
    value = int.parse(orMore ? count[1]! : count[2]!);
    op = switch (count[1]) {
      'more than' || 'over' => '>',
      'fewer than' || 'less than' || 'under' => '<',
      _ => '>=',
    };
  } else if (line != null && (entering || leaving || has(r'cross\w*|through|passes|gate|line'))) {
    kind = Kind.crossing;
    zone = line.name;
    direction = has('through|cross\\w*|passes') || entering == leaving ? 'any' : (entering ? 'in' : 'out');
    if (direction == 'any') notes.add('Both directions count.');
  } else if (has(
        r"empty|nobody|no ?one|gone|missing|disappears?|taken|removed|unattended|absent|not there|isn't there|moved",
      ) ||
      (leaving && line == null)) {
    kind = Kind.absence;
    if (noun != 'person') notes.add('It starts counting after it has seen the $noun once.');
  } else if (has(r'stays?|staying|waits?|waiting|loiter\w*|longer than|more than \d+')) {
    kind = Kind.dwell;
  } else if (entering) {
    notes.add('This camera has no line to cross, so I alert when a $noun is seen.');
  }

  seconds ??= switch (kind) {
    Kind.absence => 10,
    Kind.dwell => 10,
    _ => 2,
  };
  if (time == null && (kind == Kind.absence || kind == Kind.dwell)) {
    notes.add('You gave no time, so I used 10 seconds.');
  }

  return Compiled.rule(
    Rule(
      id: id,
      text: text.trim(),
      cameraId: camera.id,
      kind: kind,
      classes: classes,
      noun: noun,
      zone: zone,
      op: op,
      value: value,
      seconds: seconds,
      direction: direction,
      hours: hours,
      critical: has('urgent\\w*|critical|emergency|immediately'),
    ),
    notes,
  );
}

int _clock(String at, String half) {
  final parts = at.split(':');
  final h = int.parse(parts[0]) % 12 + (half == 'pm' ? 12 : 0);
  return h * 60 + (parts.length > 1 ? int.parse(parts[1]) : 0);
}

String _digits(String s) {
  const words = ['zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten'];
  for (var i = 0; i < words.length; i++) {
    // "no one" is nobody, not a number.
    s = s.replaceAllMapped(RegExp('(?<!\\bno )\\b${words[i]}\\b'), (_) => '$i');
  }
  return s.replaceAll(RegExp(r'\ba minute\b'), '1 minute').replaceAll(RegExp(r'\bhalf a minute\b'), '30 seconds');
}

/// Objects before people, so "someone takes my laptop" watches the laptop.
const _things = <(String, List<String>, String)>[
  ('laptops?', ['laptop'], 'laptop'),
  ('(?:cell ?|mobile )?phones?|mobiles?', ['cell phone'], 'phone'),
  ('bottles?', ['bottle'], 'bottle'),
  ('cups?|mugs?', ['cup'], 'cup'),
  ('backpacks?|school ?bags?', ['backpack'], 'backpack'),
  ('bags?|handbags?|purses?', ['handbag', 'backpack', 'suitcase'], 'bag'),
  ('suitcases?|luggage', ['suitcase'], 'suitcase'),
  ('books?', ['book'], 'book'),
  ('keyboards?', ['keyboard'], 'keyboard'),
  ('chairs?', ['chair'], 'chair'),
  ('umbrellas?', ['umbrella'], 'umbrella'),
  ('motor ?cycles?|motor ?bikes?', ['motorcycle'], 'motorcycle'),
  ('bicycles?|bikes?|cycles?', ['bicycle', 'motorcycle'], 'bike'),
  ('vehicles?|traffic', ['car', 'motorcycle', 'bus', 'truck'], 'vehicle'),
  ('cars?', ['car'], 'car'),
  ('trucks?', ['truck'], 'truck'),
  ('bus|buses', ['bus'], 'bus'),
  ('dogs?', ['dog'], 'dog'),
  ('cats?', ['cat'], 'cat'),
  ('birds?', ['bird'], 'bird'),
  ('cows?|cattle|buffalo', ['cow'], 'cow'),
  ('goats?|sheep', ['sheep'], 'sheep'),
  (
    "any ?one|any ?body|some ?one|some ?body|persons?|people|man|men|woman|women|students?|workers?|staff|customers?|visitors?|strangers?|child|children|kids?|guards?|thief|thieves|intruders?|teachers?|crowds?|shoppers?",
    ['person'],
    'person',
  ),
];
