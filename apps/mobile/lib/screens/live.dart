import 'package:flutter/material.dart';

import '../core/compiler.dart';
import '../core/sources.dart';
import '../main.dart';
import '../theme.dart';
import 'about.dart';
import 'find.dart';
import 'watch.dart';

void openCamera(BuildContext context, String id) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => WatchScreen(cameraId: id)));

class LiveScreen extends StatelessWidget {
  const LiveScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tones, text = Theme.of(context).textTheme;
    final store = Services.store(context);
    String watching(CameraInfo c) {
      final n = store.rulesFor(c.id).where((r) => r.active).length;
      return n == 0 ? 'No rules yet' : '$n ${n == 1 ? 'rule' : 'rules'}';
    }

    final phone = store.camera(phoneId);
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        PageHead(
          'Live',
          'Everything is checked on this phone, not in the cloud.',
          action: IconButton(
            tooltip: 'How it works',
            icon: const Icon(Icons.info_outline),
            onPressed: () => showAbout(context),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.photo_camera_outlined, color: t.accent),
                    const SizedBox(width: 10),
                    Expanded(child: Text("Use this phone's camera", style: text.titleMedium)),
                    Text(watching(phone), style: text.bodySmall),
                  ],
                ),
                const SizedBox(height: 8),
                Text('Point it at a door, a desk or a room, then tell it what to watch for.', style: text.bodyMedium),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(onPressed: () => openCamera(context, phoneId), child: const Text('Open camera')),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
          child: Row(
            children: [
              Expanded(child: Text('Cameras on your Wi-Fi', style: text.titleMedium)),
              OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42)),
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const FindScreen())),
                child: const Text('Find cameras'),
              ),
            ],
          ),
        ),
        if (store.networkCameras.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text('CamMind can find IP cameras on the same Wi-Fi and watch them for you.', style: text.bodySmall),
          ),
        for (final c in store.networkCameras)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Panel(
              padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
              onTap: () => openCamera(context, c.id),
              child: Row(
                children: [
                  Icon(Icons.videocam_outlined, color: t.accent),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.name, style: text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 2),
                        Text('${c.host} · ${watching(store.camera(c.id))}', style: text.bodySmall),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Camera options',
                    icon: Icon(Icons.more_vert, color: t.muted),
                    onSelected: (_) => store.removeCamera(c.id),
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'remove', child: Text('Remove camera and its rules')),
                    ],
                  ),
                ],
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 4),
          child: Text('Sample cameras', style: text.titleMedium),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Text('Recorded clips, checked live by the same detector.', style: text.bodySmall),
        ),
        for (final c in sampleCameras)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Panel(
              padding: EdgeInsets.zero,
              onTap: () => openCamera(context, c.id),
              child: Row(
                children: [
                  SizedBox(width: 132, height: 78, child: ClipStill(c.id)),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.name, style: text.titleMedium),
                        const SizedBox(height: 2),
                        Text('${c.site} · ${watching(c)}', style: text.bodySmall),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: t.muted),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// One frame of a sample clip.
class ClipStill extends StatefulWidget {
  const ClipStill(this.id, {super.key});
  final String id;
  @override
  State<ClipStill> createState() => _ClipStillState();
}

class _ClipStillState extends State<ClipStill> {
  late final _clip = SampleClip.load(widget.id);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _clip,
    builder: (_, s) => s.data == null
        ? ColoredBox(color: context.tones.line)
        : Image.memory(s.data![s.data!.count ~/ 2], fit: BoxFit.cover, cacheWidth: 400, gaplessPlayback: true),
  );
}
