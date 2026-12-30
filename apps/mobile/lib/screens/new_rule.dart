import 'package:flutter/material.dart';

import '../core/compiler.dart';
import '../core/sources.dart';
import '../main.dart';
import '../theme.dart';
import 'live.dart';

const _examples = {
  phoneId: [
    'Alert me if anyone comes in',
    'Tell me if my laptop is gone for 5 seconds',
    'Alert me if more than 2 people are here',
    'Tell me if the room is empty for 20 seconds',
  ],
  'home_backdoor': [
    'Alert me if anyone stands at the back door',
    'Alert me if anyone stays at the back door for 6 seconds',
    'Tell me when my brother comes home',
  ],
  'school_gate': ['Tell security if anyone enters through the gate', 'Alert me if a car is at the gate after 10 PM'],
  'workshop_press': ['Alert me if 2 or more people are in the press area', 'Flag any worker without a helmet'],
  'office_reception': [
    'Alert me if more than 3 people are on the shop floor',
    'Tell me if the shop floor is empty for 5 seconds',
  ],
};

const _networkExamples = [
  'Alert me if anyone comes in',
  'Alert me if anyone stays for more than 10 seconds',
  'Alert me if a car is seen after 10 PM',
  'Alert me if more than 3 people are here',
];

class NewRuleScreen extends StatefulWidget {
  const NewRuleScreen({super.key, required this.cameraId, this.fromCamera = false});
  final String cameraId;
  final bool fromCamera; // the camera screen is already open underneath
  @override
  State<NewRuleScreen> createState() => _NewRuleScreenState();
}

class _NewRuleScreenState extends State<NewRuleScreen> {
  final _text = TextEditingController();
  late String _camera = widget.cameraId;
  Compiled? _result;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _check() {
    if (_text.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(
      () => _result = compile(
        _text.text,
        Services.store(context).camera(_camera),
        id: '${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
  }

  void _start() {
    Services.store(context).addRule(_result!.rule!);
    final navigator = Navigator.of(context);
    navigator.pop();
    if (!widget.fromCamera || _camera != widget.cameraId) openCamera(navigator.context, _camera);
  }

  @override
  Widget build(BuildContext context) {
    final store = Services.store(context);
    final text = Theme.of(context).textTheme, t = context.tones;
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('New rule')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          children: [
            DropdownButtonFormField<String>(
              initialValue: _camera,
              isExpanded: true,
              decoration: fieldLook(context, 'Camera'),
              dropdownColor: t.surface,
              items: [
                for (final c in store.cameras)
                  DropdownMenuItem(
                    value: c.id,
                    child: Text('${c.name} · ${c.site}', style: text.bodyLarge, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() {
                _camera = v!;
                _result = null;
              }),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _text,
              minLines: 2,
              maxLines: 4,
              style: text.bodyLarge,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _check(),
              onChanged: (_) {
                if (_result != null) setState(() => _result = null);
              },
              decoration: fieldLook(context, 'What should it watch for?'),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: result?.rule == null
                  ? FilledButton(onPressed: _check, child: const Text('Check rule'))
                  : OutlinedButton(onPressed: _check, child: const Text('Check again')),
            ),
            const SizedBox(height: 20),
            if (result == null) ...[
              Text('Examples', style: text.titleMedium),
              const SizedBox(height: 4),
              for (final e in (_examples[_camera] ?? _networkExamples))
                InkWell(
                  onTap: () {
                    _text.text = e;
                    _check();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      children: [
                        Expanded(child: Text(e, style: text.bodyMedium)),
                        Icon(Icons.north_west, size: 16, color: t.muted),
                      ],
                    ),
                  ),
                ),
            ] else if (result.rule == null)
              _refusal(result)
            else
              _understood(result),
          ],
        ),
      ),
    );
  }

  Widget _refusal(Compiled c) {
    final text = Theme.of(context).textTheme, t = context.tones;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(c.problem!, style: text.titleMedium?.copyWith(color: t.warn)),
          const SizedBox(height: 6),
          Text(c.hint!, style: text.bodyMedium),
        ],
      ),
    );
  }

  Widget _understood(Compiled c) {
    final text = Theme.of(context).textTheme, t = context.tones;
    final r = c.rule!;
    Widget row(String name, String value) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(name, style: text.bodyMedium?.copyWith(color: t.muted)),
          ),
          Expanded(
            child: Text(value, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('What CamMind understood', style: text.titleMedium),
              row('Look for', '${r.noun[0].toUpperCase()}${r.noun.substring(1)}'),
              row('Where', r.zone ?? 'Anywhere in view'),
              row('Alert when', r.condition),
              row('Hours', r.hours == null ? 'Always' : '${r.hours}'),
              row('Then', 'Notify this phone, with a picture'),
              if (c.assumptions.isNotEmpty) ...[
                const SizedBox(height: 14),
                Divider(color: t.line, height: 1),
                for (final a in c.assumptions)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(a, style: text.bodySmall),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton(onPressed: _start, child: const Text('Start watching')),
        ),
      ],
    );
  }
}
