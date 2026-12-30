import 'package:flutter/material.dart';

import '../theme.dart';

void showAbout(BuildContext context) {
  final t = context.tones, text = Theme.of(context).textTheme;
  Widget part(String title, String body) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: text.titleMedium),
        const SizedBox(height: 4),
        Text(body, style: text.bodyMedium?.copyWith(color: t.muted)),
      ],
    ),
  );
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: t.surface,
    builder: (_) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('How CamMind works', style: text.headlineMedium?.copyWith(fontSize: 22)),
              part('1. You write a rule', 'In plain English. CamMind shows what it understood before it starts.'),
              part(
                '2. The phone watches',
                'A detector finds people, vehicles, animals and common objects in each picture.',
              ),
              part('3. Fixed rules decide', 'Areas, counts, times and hours are checked the same way every time.'),
              part('4. You get proof', 'Every alert has a picture and the reason it fired.'),
              part(
                'Network cameras',
                'CamMind asks the devices on your Wi-Fi whether they are cameras (ONVIF, RTSP or JPEG streams). It only '
                    'talks to addresses on your own network and never guesses passwords. Camera logins are kept in the '
                    "app's private storage on this phone.",
              ),
              part(
                'What this phone version leaves out',
                'It watches while a camera is open on screen. Checks such as helmets, Slack alerts and '
                    'freer wording need the CamMind PC version. It never recognises who someone is.',
              ),
              part(
                'Credits',
                'Detector: D-FINE-S (Apache 2.0) on ONNX Runtime (MIT). Streaming: AndroidX Media3 (Apache 2.0). Sample clips: Intel IoT DevKit sample videos, '
                    'CC BY 4.0, shortened and resized. Font: Inter (OFL). Made by Witnex Labs.',
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
