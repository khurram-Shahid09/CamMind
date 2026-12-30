import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'compiler.dart';
import 'engine.dart';
import 'network.dart';
import 'sources.dart';
import 'spec.dart';

class Alert {
  Alert({
    required this.id,
    required this.rule,
    required this.camera,
    required this.reason,
    required this.at,
    required this.boxes,
    required this.critical,
    required this.zone,
    required this.aspect,
    this.verdict,
  });

  final String id, rule, camera, reason;
  final DateTime at;
  final List<(String, double, Rect)> boxes;
  final bool critical;
  final Zone? zone;
  final double aspect;
  bool? verdict; // true = confirmed, false = false alarm

  Map<String, dynamic> toJson() => {
    'id': id,
    'rule': rule,
    'camera': camera,
    'reason': reason,
    'at': at.toIso8601String(),
    'critical': critical,
    'zone': zone?.toJson(),
    'aspect': aspect,
    'verdict': verdict,
    'boxes': [
      for (final (l, s, r) in boxes) [l, s, r.left, r.top, r.right, r.bottom],
    ],
  };

  static Alert fromJson(Map<String, dynamic> j) {
    double d(dynamic v) => (v as num).toDouble();
    return Alert(
      id: j['id'],
      rule: j['rule'],
      camera: j['camera'],
      reason: j['reason'],
      at: DateTime.parse(j['at']),
      critical: j['critical'],
      zone: j['zone'] == null ? null : Zone.fromJson(j['zone']),
      aspect: d(j['aspect']),
      verdict: j['verdict'],
      boxes: [for (final b in j['boxes']) (b[0] as String, d(b[1]), Rect.fromLTRB(d(b[2]), d(b[3]), d(b[4]), d(b[5])))],
    );
  }
}

/// Everything the app remembers, in one JSON file plus one JPEG per alert, on this phone only.
class Store extends ChangeNotifier {
  Store(this._dir);

  static const _keep = 100;
  final Directory _dir;
  final rules = <Rule>[];
  final alerts = <Alert>[]; // newest first
  final networkCameras = <NetCamera>[];
  final areas = <String, Rect>{}; // the marked area on each camera that has one
  int unread = 0;
  Future<void> _saving = Future.value();

  File get _file => File('${_dir.path}/cammind.json');
  File picture(String id) => File('${_dir.path}/alert_$id.jpg');
  final _pictures = <String, Uint8List>{};
  Uint8List? pictureBytes(String id) => _pictures[id] ??= () {
    final f = picture(id);
    return f.existsSync() ? f.readAsBytesSync() : Uint8List(0);
  }();

  List<CameraInfo> get cameras => [
    CameraInfo(phoneId, 'This phone', 'Live camera', [?_marked(phoneId)]),
    for (final c in networkCameras) CameraInfo(c.id, c.name, c.host, [?_marked(c.id)]),
    ...sampleCameras,
  ];
  Zone? _marked(String id) {
    final a = areas[id];
    return a == null ? null : Zone('Marked area', [a.topLeft, a.topRight, a.bottomRight, a.bottomLeft]);
  }

  static bool isSample(String id) => sampleCameras.any((c) => c.id == id);

  void addCamera(NetCamera c) {
    networkCameras.add(c);
    _changed();
  }

  void removeCamera(String id) {
    networkCameras.removeWhere((c) => c.id == id);
    rules.removeWhere((r) => r.cameraId == id);
    areas.remove(id);
    _changed();
  }

  CameraInfo camera(String id) => cameras.firstWhere((c) => c.id == id);
  List<Rule> rulesFor(String cameraId) => rules.where((r) => r.cameraId == cameraId).toList();

  void load() {
    if (!_file.existsSync()) {
      _seed();
      return;
    }
    try {
      final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      rules.addAll([for (final r in j['rules']) Rule.fromJson(r)]);
      alerts.addAll([for (final a in j['alerts']) Alert.fromJson(a)]);
      Rect rect(dynamic a) => Rect.fromLTRB(a[0].toDouble(), a[1].toDouble(), a[2].toDouble(), a[3].toDouble());
      if (j['area'] != null) areas[phoneId] = rect(j['area']); // version 1.0
      (j['areas'] as Map? ?? {}).forEach((k, v) => areas[k] = rect(v));
      networkCameras.addAll([for (final c in j['cameras'] ?? []) NetCamera.fromJson(c)]);
      // A rule whose camera is gone cannot run.
      final known = {for (final c in cameras) c.id};
      rules.removeWhere((r) => !known.contains(r.cameraId));
    } catch (_) {
      // A half-written file must not stop the app from opening.
      rules.clear();
      alerts.clear();
      areas.clear();
      networkCameras.clear();
      _seed();
    }
  }

  void _seed() {
    for (final (camera, text) in const [
      ('school_gate', 'Tell security if anyone enters through the gate'),
      ('office_reception', 'Alert me if more than 2 people are on the shop floor'),
    ]) {
      rules.add(compile(text, this.camera(camera), id: 'seed_$camera').rule!);
    }
  }

  void addRule(Rule r) {
    rules.insert(0, r);
    _changed();
  }

  void removeRule(Rule r) {
    rules.remove(r);
    _changed();
  }

  void toggle(Rule r, bool on) {
    r.active = on;
    _changed();
  }

  void setArea(String cameraId, Rect? r) {
    if (r != null) {
      areas[cameraId] = r;
    } else {
      areas.remove(cameraId);
      for (final rule in rules.where((x) => x.cameraId == cameraId && x.zone != null)) {
        rule.active = false;
      }
    }
    _changed();
  }

  Alert addAlert(Hit hit, CameraInfo camera, double aspect, Uint8List jpeg) {
    final id = '${hit.at.microsecondsSinceEpoch}';
    final a = Alert(
      id: id,
      rule: hit.rule.text,
      camera: camera.name,
      reason: hit.reason,
      at: hit.at,
      critical: hit.rule.critical,
      zone: camera.zones.where((z) => z.name == hit.rule.zone).firstOrNull,
      aspect: aspect,
      boxes: [for (final t in hit.tracks) (t.label, t.score, t.box)],
    );
    _pictures[id] = jpeg;
    picture(id).writeAsBytes(jpeg).ignore();
    alerts.insert(0, a);
    while (alerts.length > _keep) {
      _forget(alerts.removeLast());
    }
    unread++;
    _changed();
    return a;
  }

  void _forget(Alert a) {
    _pictures.remove(a.id);
    picture(a.id).delete().ignore();
  }

  void clearAlerts() {
    alerts.forEach(_forget);
    alerts.clear();
    unread = 0;
    _changed();
  }

  void judge(Alert a, bool verdict) {
    a.verdict = verdict;
    _changed();
  }

  void markRead() {
    if (unread == 0) return;
    unread = 0;
    notifyListeners();
  }

  void _changed() {
    notifyListeners();
    final text = jsonEncode({
      'rules': [for (final r in rules) r.toJson()],
      'alerts': [for (final a in alerts) a.toJson()],
      'areas': areas.map((k, a) => MapEntry(k, [a.left, a.top, a.right, a.bottom])),
      'cameras': [for (final c in networkCameras) c.toJson()],
    });
    _saving = _saving.then((_) => _file.writeAsString(text)).then((_) {}, onError: (_) {});
  }
}
