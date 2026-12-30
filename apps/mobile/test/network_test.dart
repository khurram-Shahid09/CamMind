import 'dart:io';
import 'dart:typed_data';

import 'package:cammind/core/net_source.dart';
import 'package:cammind/core/network.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_camera.dart';

/// Real sockets on this PC against a pretend camera.
void main() {
  late FakeCamera cam;
  tearDown(() => cam.stop());
  Future<void> begin(FakeCamera c) => (cam = c).start();
  LocalNetwork net() =>
      LocalNetwork(hosts: [FakeCamera.host], probeTo: (FakeCamera.host, cam.udp.port), ports: [cam.rtsp.port]);
  Matcher problem({required bool login}) => throwsA(isA<CameraProblem>().having((e) => e.login, 'login', login));

  test('scan finds an ONVIF camera once, with its name', () async {
    await begin(FakeCamera());
    final steps = <double>[];
    final found = await net().scan(steps.add).toList();
    expect(found, hasLength(1));
    expect((found.single.link, found.single.title), (Link.onvif, 'Front Door DS-2CD1023'));
    expect(steps.last, 1);
  });

  test('scan finds a camera that does not announce itself', () async {
    await begin(FakeCamera());
    final quiet = LocalNetwork(hosts: [FakeCamera.host], probeTo: (FakeCamera.host, 9), ports: [9, cam.rtsp.port]);
    final found = await quiet.scan((_) {}).toList();
    expect(found.single.link, Link.rtsp);
  });

  test('ONVIF login works with a wrong camera clock, and picks the smaller stream', () async {
    await begin(FakeCamera(skew: const Duration(hours: 5)));
    final f = (await net().scan((_) {}).toList()).single;
    final u = await net().connect(f, 'admin', cam.pass);
    expect((u.host, u.port, u.path), (FakeCamera.host, cam.rtsp.port, '/live'));
    expect(u.queryParameters['profile'], 'sub');
    expect(loginOf(Uri.parse('$u')), ('admin', cam.pass));
    expect(cam.badLogins, 0);
  });

  test('a wrong password is tried once, not at every address', () async {
    await begin(FakeCamera());
    final f = (await net().scan((_) {}).toList()).single;
    await expectLater(net().connect(f, 'admin', 'nope'), problem(login: true));
    expect(cam.badLogins, 1);
    final direct = Found(FakeCamera.host, cam.rtsp.port, Link.rtsp);
    await expectLater(net().connect(direct, 'admin', 'nope'), problem(login: true));
    expect(cam.badLogins, 2);
  });

  test('RTSP without ONVIF: finds the stream path', () async {
    await begin(FakeCamera());
    final u = await net().connect(Found(FakeCamera.host, cam.rtsp.port, Link.rtsp), 'admin', cam.pass);
    expect(u.path, '/stream1');
  });

  test('addresses outside the local network are refused', () async {
    await begin(FakeCamera());
    for (final a in ['rtsp://8.8.8.8/live', 'http://example.com/video', 'rtsp://192.169.1.1/']) {
      await expectLater(net().check(Uri.parse(a)), problem(login: false), reason: a);
    }
    for (final a in ['192.168.1.5', '10.1.2.3', '172.16.0.1', 'cam.local']) {
      expect(isLocal(a), true, reason: a);
    }
    expect([isLocal('172.32.0.1'), isLocal('1.2.3'), isLocal('')], [false, false, false]);
  });

  test('digest matches the RFC 2069 example (as corrected by its errata)', () async {
    await begin(FakeCamera());
    final a = LocalNetwork.authorize(
      'WWW-Authenticate: Digest realm="testrealm@host.com", nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093"',
      'GET',
      '/dir/index.html',
      'Mufasa',
      'CircleOfLife',
    );
    expect(a, contains('response="1949323746fe6a43ef61f9606e7febea"'));
  });

  group('live JPEG pictures', () {
    late List<Uint8List> pictures;
    setUp(() {
      final b = File('assets/clips/home_backdoor.bin').readAsBytesSync();
      final d = ByteData.sublistView(b);
      final n = d.getUint32(0, Endian.little), body = 4 + 4 * (n + 1);
      pictures = [
        for (var i = 0; i < 3; i++)
          Uint8List.sublistView(
            b,
            body + d.getUint32(4 + 4 * i, Endian.little),
            body + d.getUint32(8 + 4 * i, Endian.little),
          ),
      ];
    });
    Uri url(String pass) => withLogin(Uri.parse('http://${FakeCamera.host}:${cam.web.port}/video'), 'admin', pass);

    test('arrive whole, after a login, and again after a drop', () async {
      await begin(FakeCamera(pictures: pictures)..dropAfterFirst = true);
      expect(await net().check(url(cam.pass)), url(cam.pass));
      cam.connections = 0;
      final s = NetSource(url(cam.pass));
      final got = <Uint8List>[];
      s.frame.add(() => got.add(s.frame.value!));
      await s.start();
      for (var i = 0; i < 80 && got.length < 4; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(got.length, greaterThanOrEqualTo(4));
      expect(got[0], pictures[0]);
      expect(cam.connections, 2);
      expect(s.note.value, null);
      expect(s.aspect, closeTo(16 / 9, .02));
      expect(s.take(), isNotNull);
      await s.stop();
    });

    test('a wrong password stops with a clear message', () async {
      await begin(FakeCamera(pictures: pictures));
      final s = NetSource(url('nope'));
      await s.start();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(s.note.value, contains('did not accept'));
      await s.stop();
    });

    test('are cut correctly whatever the chunk size', () async {
      await begin(FakeCamera());
      final stream = [
        for (final p in pictures) ...[...'--x\r\nContent-Type: image/jpeg\r\n\r\n'.codeUnits, ...p, 13, 10],
      ];
      for (final size in [1, 7, 1000, 1 << 20]) {
        final r = JpegReader();
        final out = <Uint8List>[
          for (var i = 0; i < (size == 1 ? pictures[0].length + 40 : stream.length); i += size)
            ...r.add(stream.sublist(i, (i + size).clamp(0, stream.length))),
        ];
        expect(out.length, size == 1 ? 1 : 3, reason: '$size');
        expect(out.first, pictures.first);
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });
}
