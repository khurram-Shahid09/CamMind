import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/engine.dart';
import '../core/net_source.dart';
import '../core/sources.dart';
import '../core/spec.dart';
import '../core/store.dart';
import '../core/watcher.dart';
import '../main.dart';
import '../theme.dart';
import 'alerts.dart';
import 'new_rule.dart';
import 'overlay.dart';
import 'rules.dart';

/// Replaced in tests, where time and frames are driven by hand.
Source Function(String cameraId, Store store) sourceFor = (id, store) => id == phoneId
    ? PhoneSource()
    : Store.isSample(id)
    ? ClipSource(id)
    : NetSource(store.networkCameras.firstWhere((c) => c.id == id).uri);
DateTime Function() watchClock = DateTime.now;
void Function(Watcher w)? onWatcher;

class WatchScreen extends StatefulWidget {
  const WatchScreen({super.key, required this.cameraId});
  final String cameraId;
  @override
  State<WatchScreen> createState() => _WatchScreenState();
}

class _WatchScreenState extends State<WatchScreen> with WidgetsBindingObserver {
  Watcher? _watcher;
  bool _editing = false;

  bool get _phone => widget.cameraId == phoneId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_watcher == null) _begin();
  }

  void _begin() {
    final w = _watcher = Watcher(
      cameraId: widget.cameraId,
      source: sourceFor(widget.cameraId, Services.store(context)),
      detector: Services.detectorOf(context),
      store: Services.store(context),
      clock: watchClock,
    );
    onWatcher?.call(w);
    unawaited(w.start());
  }

  void _restart() {
    final old = _watcher;
    setState(_begin);
    old?.close();
  }

  // Android takes the camera away in the background, so stop cleanly and start again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _watcher?.close();
      _paused = true;
    } else if (state == AppLifecycleState.resumed && _paused) {
      _paused = false;
      _restart();
    }
  }

  bool _paused = false;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watcher?.close();
    super.dispose();
  }

  Future<void> _newRule() async {
    unawaited(const MethodChannel('cammind/detector').invokeMethod<void>('askNotifications').catchError((_) {}));
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => NewRuleScreen(cameraId: widget.cameraId, fromCamera: true)));
  }

  @override
  Widget build(BuildContext context) {
    final store = Services.store(context);
    final w = _watcher!;
    final camera = store.camera(widget.cameraId);
    final area = store.areas[widget.cameraId];
    final rules = store.rulesFor(widget.cameraId);
    final text = Theme.of(context).textTheme, t = context.tones;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          Store.isSample(widget.cameraId) ? '${camera.name} · ${camera.site}' : camera.name,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (!Store.isSample(widget.cameraId) && !_editing)
            TextButton(
              onPressed: () {
                if (area == null) store.setArea(widget.cameraId, const Rect.fromLTRB(.2, .4, .8, .9));
                setState(() => _editing = true);
              },
              child: Text(area == null ? 'Mark area' : 'Edit area'),
            ),
          if (_editing) ...[
            TextButton(
              onPressed: () {
                store.setArea(widget.cameraId, null);
                setState(() => _editing = false);
              },
              child: Text('Remove', style: TextStyle(color: t.danger)),
            ),
            TextButton(onPressed: () => setState(() => _editing = false), child: const Text('Done')),
          ],
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: w,
          builder: (context, _) {
            final hot = w.latestAt != null && watchClock().difference(w.latestAt!) < const Duration(seconds: 5);
            return ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                _view(w, camera.zones, hot),
                _status(w),
                if (hot) _banner(w),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                  child: Row(
                    children: [
                      Expanded(child: Text('Rules on this camera', style: text.titleMedium)),
                      FilledButton(
                        style: FilledButton.styleFrom(minimumSize: const Size(0, 42)),
                        onPressed: _newRule,
                        child: const Text('New rule'),
                      ),
                    ],
                  ),
                ),
                if (rules.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                      'Nothing is being watched for yet. Add a rule in plain English, for example '
                      '"${_phone ? 'Tell me if my laptop is gone' : 'Alert me if anyone stays at the door for 10 seconds'}".',
                      style: text.bodyMedium?.copyWith(color: t.muted),
                    ),
                  ),
                for (final r in rules)
                  Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 10), child: RuleTile(r, showCamera: false)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _view(Watcher w, List<Zone> zones, bool hot) {
    final source = w.source;
    final Widget picture;
    if (w.error != null) {
      picture = _problem(w.error!);
    } else if (source is PictureSource) {
      picture = _ClipView(source);
    } else if (source is PhoneSource && source.controller != null && source.controller!.value.isInitialized) {
      picture = CameraPreview(source.controller!);
    } else {
      picture = const Center(child: CircularProgressIndicator());
    }
    final maxHeight = MediaQuery.sizeOf(context).height * .56;
    return Container(
      color: Colors.black,
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Center(
        heightFactor: 1,
        child: AspectRatio(
          aspectRatio: source.aspect,
          child: Stack(
            fit: StackFit.expand,
            children: [
              picture,
              if (w.error == null)
                IgnorePointer(
                  child: CustomPaint(
                    painter: SceneOverlay(
                      zones: _editing ? const [] : zones,
                      boxes: [for (final x in _shown(w)) (x.label, x.score, x.box)],
                      hot: hot,
                    ),
                  ),
                ),
              if (_editing) _AreaEditor(widget.cameraId),
            ],
          ),
        ),
      ),
    );
  }

  /// What the rules here look for; with no rules, everything the detector is fairly sure of.
  List<Track> _shown(Watcher w) {
    final wanted = {
      for (final r in Services.store(context).rulesFor(widget.cameraId))
        if (r.active) ...r.classes,
    };
    return w.tracks.where((t) => wanted.isEmpty ? t.score >= .6 : wanted.contains(t.label)).toList();
  }

  Widget _problem(String error) {
    final denied = error.contains('AccessDenied') || error.contains('ermission');
    return ColoredBox(
      color: const Color(0xFF12161E),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                denied
                    ? 'CamMind needs the camera. Allow it in Settings > Apps > CamMind > Permissions, then try again.'
                    : "The camera could not start.\n$error",
                textAlign: TextAlign.center,
                maxLines: 7,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: _restart, child: const Text('Try again')),
            ],
          ),
        ),
      ),
    );
  }

  Widget _status(Watcher w) {
    final t = context.tones, text = Theme.of(context).textTheme;
    final counts = <String, int>{};
    for (final x in _shown(w)) {
      counts[x.label] = (counts[x.label] ?? 0) + 1;
    }
    final seen = counts.isEmpty
        ? 'Nothing found right now'
        : (counts.entries.toList()..sort(
                (a, b) => a.key == 'person'
                    ? -1
                    : b.key == 'person'
                    ? 1
                    : b.value - a.value,
              ))
              .take(3)
              .map((e) => '${e.value} ${e.key == 'person' && e.value > 1 ? 'people' : e.key}')
              .join(', ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Row(
        children: [
          Icon(Icons.circle, size: 9, color: w.running && w.ready ? t.ok : t.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              w.error != null
                  ? 'Stopped'
                  : !w.ready
                  ? 'Loading the detector…'
                  : seen,
              style: text.bodyMedium,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (w.ms > 0) Text('${w.ms} ms per check', style: text.bodySmall),
        ],
      ),
    );
  }

  Widget _banner(Watcher w) {
    final t = context.tones, text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      child: Material(
        color: t.danger.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => openAlert(context, w.latest!),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(Icons.notifications_active, color: t.danger),
                const SizedBox(width: 12),
                Expanded(child: Text(w.latest!.reason, style: text.titleMedium)),
                const SizedBox(width: 12),
                Text('View', style: text.titleMedium?.copyWith(color: t.danger, fontSize: 14)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ClipView extends StatefulWidget {
  const _ClipView(this.source);
  final PictureSource source;
  @override
  State<_ClipView> createState() => _ClipViewState();
}

class _ClipViewState extends State<_ClipView> {
  void _update() => setState(() {});

  @override
  void initState() {
    super.initState();
    widget.source.frame.add(_update);
  }

  @override
  void didUpdateWidget(_ClipView old) {
    super.didUpdateWidget(old);
    old.source.frame.remove(_update);
    widget.source.frame.add(_update);
  }

  @override
  void dispose() {
    widget.source.frame.remove(_update);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.source.frame.value;
    return ValueListenableBuilder(
      valueListenable: widget.source.note,
      builder: (context, note, _) => Stack(
        fit: StackFit.expand,
        children: [
          if (bytes != null) Image.memory(bytes, fit: BoxFit.fill, gaplessPlayback: true),
          if (note != null)
            ColoredBox(
              color: Colors.black.withValues(alpha: bytes == null ? 1 : .6),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    note,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ),
            )
          else if (bytes == null)
            const Center(child: CircularProgressIndicator()),
        ],
      ),
    );
  }
}

/// Drag the box to move it, or a corner to resize it.
class _AreaEditor extends StatelessWidget {
  const _AreaEditor(this.cameraId);
  final String cameraId;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final store = Services.store(context);
      final r = store.areas[cameraId]!;
      final w = box.maxWidth, h = box.maxHeight;
      const grip = 44.0, least = .12;
      Widget corner(bool left, bool top) => Positioned(
        left: (left ? r.left : r.right) * w - grip / 2,
        top: (top ? r.top : r.bottom) * h - grip / 2,
        width: grip,
        height: grip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (d) {
            final dx = d.delta.dx / w, dy = d.delta.dy / h;
            store.setArea(
              cameraId,
              Rect.fromLTRB(
                left ? (r.left + dx).clamp(0, r.right - least) : r.left,
                top ? (r.top + dy).clamp(0, r.bottom - least) : r.top,
                left ? r.right : (r.right + dx).clamp(r.left + least, 1),
                top ? r.bottom : (r.bottom + dy).clamp(r.top + least, 1),
              ),
            );
          },
          child: const Center(
            child: DecoratedBox(
              decoration: BoxDecoration(color: Color(0xFFFBBF24), shape: BoxShape.circle),
              child: SizedBox(width: 20, height: 20),
            ),
          ),
        ),
      );
      return Stack(
        children: [
          Positioned(
            left: r.left * w,
            top: r.top * h,
            width: r.width * w,
            height: r.height * h,
            child: GestureDetector(
              onPanUpdate: (d) {
                final dx = (d.delta.dx / w).clamp(-r.left, 1 - r.right);
                final dy = (d.delta.dy / h).clamp(-r.top, 1 - r.bottom);
                store.setArea(cameraId, r.shift(Offset(dx, dy)));
              },
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0x33FBBF24),
                  border: Border.all(color: const Color(0xFFFBBF24), width: 2),
                ),
              ),
            ),
          ),
          for (final left in [true, false])
            for (final top in [true, false]) corner(left, top),
        ],
      );
    },
  );
}
