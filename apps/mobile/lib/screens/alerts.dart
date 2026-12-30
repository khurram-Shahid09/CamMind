import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/store.dart';
import '../main.dart';
import '../theme.dart';
import 'overlay.dart';

void openAlert(BuildContext context, Alert a) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AlertScreen(a)));

String _two(int n) => n.toString().padLeft(2, '0');
String _time(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _when(DateTime t) => '${t.day} ${_months[t.month - 1]}, ${_time(t)}';

class AlertsScreen extends StatelessWidget {
  const AlertsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = Services.store(context);
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        PageHead(
          'Alerts',
          'Saved on this phone, with the picture that caused each one.',
          action: store.alerts.isEmpty
              ? null
              : TextButton(onPressed: () => _confirmClear(context, store), child: const Text('Clear')),
        ),
        Expanded(
          child: store.alerts.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(40),
                    child: Text(
                      'No alerts yet. Open a camera with a rule and they appear here.',
                      textAlign: TextAlign.center,
                      style: text.bodySmall,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  itemCount: store.alerts.length,
                  itemBuilder: (context, i) {
                    final a = store.alerts[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Panel(
                        padding: EdgeInsets.zero,
                        onTap: () => openAlert(context, a),
                        child: Row(
                          children: [
                            SizedBox(width: 104, height: 84, child: _picture(store, a, fit: BoxFit.cover, width: 320)),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      a.reason,
                                      style: text.titleMedium?.copyWith(fontSize: 15),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 3),
                                    Text('${a.camera} · ${_when(a.at)}', style: text.bodySmall),
                                  ],
                                ),
                              ),
                            ),
                            Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: _verdict(context, a)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _confirmClear(BuildContext context, Store store) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: c.tones.surface,
        title: const Text('Delete all alerts?'),
        content: const Text('The pictures are deleted too.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text('Delete', style: TextStyle(color: c.tones.danger)),
          ),
        ],
      ),
    );
    if (yes ?? false) store.clearAlerts();
  }
}

Widget _verdict(BuildContext context, Alert a) => switch (a.verdict) {
  true => Icon(Icons.check_circle, color: context.tones.ok, size: 20, semanticLabel: 'Confirmed'),
  false => Icon(Icons.cancel, color: context.tones.muted, size: 20, semanticLabel: 'False alarm'),
  null => Icon(Icons.chevron_right, color: context.tones.muted),
};

Widget _picture(Store store, Alert a, {BoxFit fit = BoxFit.fill, int? width}) {
  final bytes = store.pictureBytes(a.id);
  return bytes == null || bytes.isEmpty
      ? const ColoredBox(color: Color(0xFF232A36))
      : Image.memory(bytes, fit: fit, cacheWidth: width, gaplessPlayback: true);
}

class AlertScreen extends StatelessWidget {
  const AlertScreen(this.alert, {super.key});
  final Alert alert;

  @override
  Widget build(BuildContext context) {
    final store = Services.store(context);
    final text = Theme.of(context).textTheme, t = context.tones;
    return Scaffold(
      appBar: AppBar(
        title: Text(alert.camera),
        actions: [
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.share_outlined),
            onPressed: () => const MethodChannel('cammind/detector').invokeMethod<void>('share', {
              'image': store.pictureBytes(alert.id),
              'text': '${alert.reason}\n${alert.camera}, ${_when(alert.at)}',
            }).ignore(),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          children: [
            Container(
              color: Colors.black,
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .6),
              child: Center(
                heightFactor: 1,
                child: AspectRatio(
                  aspectRatio: alert.aspect,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _picture(store, alert),
                      CustomPaint(
                        painter: SceneOverlay(zones: [?alert.zone], boxes: alert.boxes),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(alert.reason, style: text.headlineMedium?.copyWith(fontSize: 22)),
                  const SizedBox(height: 4),
                  Text(_when(alert.at), style: text.bodySmall),
                  const SizedBox(height: 18),
                  Text('Your rule', style: text.bodySmall),
                  const SizedBox(height: 2),
                  Text(alert.rule, style: text.bodyLarge),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(child: _judge(context, store, true, 'Correct', t.ok)),
                      const SizedBox(width: 12),
                      Expanded(child: _judge(context, store, false, 'False alarm', t.danger)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _judge(BuildContext context, Store store, bool value, String label, Color color) {
    final on = alert.verdict == value;
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        backgroundColor: on ? color.withValues(alpha: .14) : null,
        side: BorderSide(color: on ? color : context.tones.line),
      ),
      onPressed: () => store.judge(alert, value),
      child: Text(label),
    );
  }
}
