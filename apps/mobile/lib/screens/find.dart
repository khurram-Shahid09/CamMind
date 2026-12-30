import 'dart:async';

import 'package:flutter/material.dart';

import '../core/network.dart';
import '../main.dart';
import '../theme.dart';
import 'live.dart';

/// Looks for cameras on the Wi-Fi.
class FindScreen extends StatefulWidget {
  const FindScreen({super.key});
  @override
  State<FindScreen> createState() => _FindScreenState();
}

class _FindScreenState extends State<FindScreen> {
  final _found = <Found>[];
  StreamSubscription<Found>? _scan;
  double _progress = 0;
  bool _busy = false;
  String? _problem;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scan == null) _start();
  }

  @override
  void dispose() {
    _scan?.cancel();
    super.dispose();
  }

  void _start() {
    _scan?.cancel();
    _found.clear();
    _problem = null;
    _progress = 0;
    _busy = true;
    _scan = Services.networkOf(context)
        .scan((p) {
          if (mounted) setState(() => _progress = p);
        })
        .listen(
          (f) => setState(() => _found.add(f)),
          onError: (Object e) =>
              setState(() => _problem = e is CameraProblem ? e.message : 'The network could not be checked.'),
          onDone: () => setState(() => _busy = false),
        );
  }

  Future<void> _connect(Found? f) async {
    final added = await showModalBottomSheet<NetCamera>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.tones.surface,
      builder: (_) => _ConnectSheet(f, Services.networkOf(context)),
    );
    if (added == null || !mounted) return;
    Services.store(context).addCamera(added);
    final navigator = Navigator.of(context)..pop();
    openCamera(navigator.context, added.id);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, t = context.tones;
    final have = {for (final c in Services.store(context).networkCameras) c.host};
    return Scaffold(
      appBar: AppBar(
        title: const Text('Find cameras'),
        actions: [if (!_busy) TextButton(onPressed: () => setState(_start), child: const Text('Scan again'))],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            Text(
              _busy
                  ? 'Checking your Wi-Fi…'
                  : _problem ??
                        (_found.isEmpty
                            ? 'No cameras answered.'
                            : '${_found.length} ${_found.length == 1 ? 'camera' : 'cameras'} found'),
              style: text.titleMedium,
            ),
            const SizedBox(height: 10),
            if (_busy) LinearProgressIndicator(value: _progress, minHeight: 4, borderRadius: BorderRadius.circular(2)),
            if (!_busy && _found.isEmpty && _problem == null)
              Text(
                'Check that the camera is on and on the same Wi-Fi as this phone. Some office and guest networks do not '
                'let devices see each other. If you know the address, add it below.',
                style: text.bodyMedium?.copyWith(color: t.muted),
              ),
            const SizedBox(height: 14),
            for (final f in _found)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Panel(
                  onTap: have.contains(f.host) ? null : () => _connect(f),
                  child: Row(
                    children: [
                      Icon(Icons.videocam_outlined, color: t.accent),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(f.title, style: text.titleMedium),
                            const SizedBox(height: 2),
                            Text('${f.host} · ${_kind(f.link)}', style: text.bodySmall),
                          ],
                        ),
                      ),
                      Text(
                        have.contains(f.host) ? 'Added' : 'Connect',
                        style: text.titleMedium?.copyWith(
                          fontSize: 14,
                          color: have.contains(f.host) ? t.muted : t.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: () => _connect(null), child: const Text('Add by address')),
          ],
        ),
      ),
    );
  }

  static String _kind(Link l) => switch (l) {
    Link.onvif => 'ONVIF',
    Link.rtsp => 'RTSP',
    Link.mjpeg => 'JPEG stream',
  };
}

/// Name, login and (for a camera typed by hand) the address.
class _ConnectSheet extends StatefulWidget {
  const _ConnectSheet(this.found, this.network);
  final Found? found;
  final Network network;
  @override
  State<_ConnectSheet> createState() => _ConnectSheetState();
}

class _ConnectSheetState extends State<_ConnectSheet> {
  late final _name = TextEditingController(text: widget.found?.title ?? '');
  final _address = TextEditingController(text: 'rtsp://');
  final _user = TextEditingController(), _pass = TextEditingController();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    for (final c in [_name, _address, _user, _pass]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final f = widget.found, user = _user.text.trim(), pass = _pass.text;
      final Uri url;
      if (f != null) {
        url = await widget.network.connect(f, user, pass);
      } else {
        final typed = Uri.tryParse(_address.text.trim());
        if (typed == null || typed.host.isEmpty) {
          throw const CameraProblem('Write the full address, such as rtsp://192.168.1.20:554/stream1');
        }
        url = await widget.network.check(withLogin(typed, user, pass));
      }
      if (!mounted) return;
      final name = _name.text.trim();
      Navigator.of(context).pop(
        NetCamera(
          'net_${DateTime.now().microsecondsSinceEpoch}',
          name.isEmpty ? 'Camera at ${url.host}' : name,
          '$url',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _problem = e is CameraProblem ? e.message : 'The camera could not be reached.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, t = context.tones;
    Widget field(TextEditingController c, String label, {bool secret = false, TextInputType? type}) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: TextField(
        controller: c,
        obscureText: secret,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: type,
        style: text.bodyLarge,
        decoration: fieldLook(context, label),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.found == null ? 'Add by address' : 'Connect to ${widget.found!.host}',
                style: text.headlineMedium?.copyWith(fontSize: 20),
              ),
              const SizedBox(height: 4),
              Text(
                "Use the camera's own user name and password. Leave them empty if it has none.",
                style: text.bodySmall,
              ),
              if (widget.found == null) field(_address, 'Address', type: TextInputType.url),
              field(_name, 'Name, for example Front door'),
              field(_user, 'User name'),
              field(_pass, 'Password', secret: true),
              if (_problem != null)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Text(_problem!, style: text.bodyMedium?.copyWith(color: t.warn)),
                ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: _busy ? null : _go, child: Text(_busy ? 'Connecting…' : 'Connect')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
