import 'package:flutter/material.dart';

import '../core/sources.dart';
import '../core/spec.dart';
import '../main.dart';
import '../theme.dart';
import 'live.dart';
import 'new_rule.dart';

class RulesScreen extends StatelessWidget {
  const RulesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = Services.store(context);
    return Column(
      children: [
        const PageHead('Rules', 'What your cameras watch for. A rule runs while its camera is open.'),
        Expanded(
          child: store.rules.isEmpty
              ? Center(child: Text('No rules yet.', style: Theme.of(context).textTheme.bodySmall))
              : ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  children: [
                    for (final r in store.rules)
                      Padding(padding: const EdgeInsets.only(bottom: 10), child: RuleTile(r)),
                  ],
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => NewRuleScreen(cameraId: store.networkCameras.firstOrNull?.id ?? phoneId),
                ),
              ),
              child: const Text('New rule'),
            ),
          ),
        ),
      ],
    );
  }
}

class RuleTile extends StatelessWidget {
  const RuleTile(this.rule, {super.key, this.showCamera = true});
  final Rule rule;
  final bool showCamera;

  @override
  Widget build(BuildContext context) {
    final store = Services.store(context);
    final text = Theme.of(context).textTheme, t = context.tones;
    return Panel(
      padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(rule.text, style: text.titleMedium?.copyWith(fontSize: 15)),
                const SizedBox(height: 4),
                Text(
                  [
                    if (showCamera) store.camera(rule.cameraId).name,
                    rule.condition,
                    if (rule.hours != null) '${rule.hours}',
                  ].join(' · '),
                  style: text.bodySmall,
                ),
              ],
            ),
          ),
          Switch(value: rule.active, onChanged: (v) => store.toggle(rule, v)),
          PopupMenuButton<String>(
            tooltip: 'More',
            icon: Icon(Icons.more_vert, color: t.muted),
            onSelected: (v) => v == 'open' ? openCamera(context, rule.cameraId) : store.removeRule(rule),
            itemBuilder: (_) => [
              if (showCamera) const PopupMenuItem(value: 'open', child: Text('Open camera')),
              const PopupMenuItem(value: 'delete', child: Text('Delete rule')),
            ],
          ),
        ],
      ),
    );
  }
}
