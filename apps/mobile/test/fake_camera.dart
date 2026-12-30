import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// A pretend IP camera on this PC: announces itself, speaks ONVIF, RTSP (login only) and MJPEG.
/// It checks logins by its own calculation, written from the RFC and not shared with the app.
class FakeCamera {
  FakeCamera({this.user = 'admin', this.pass = 'p@ss:w/rd 1', this.skew = Duration.zero, this.pictures = const []});
  final String user, pass;
  final Duration skew; // how wrong the camera's clock is
  final List<Uint8List> pictures;
  late HttpServer web;
  late ServerSocket rtsp;
  late RawDatagramSocket udp;
  int badLogins = 0;
  bool dropAfterFirst = false;
  int connections = 0;

  static const host = '127.0.0.1';

  Future<void> start() async {
    web = await HttpServer.bind(host, 0);
    web.listen(_web);
    rtsp = await ServerSocket.bind(host, 0);
    rtsp.listen(_rtsp);
    udp = await RawDatagramSocket.bind(host, 0);
    udp.listen((e) {
      final d = udp.receive();
      if (d == null || !utf8.decode(d.data).contains('NetworkVideoTransmitter')) return;
      udp.send(
        utf8.encode(
          '<?xml version="1.0"?><SOAP-ENV:Envelope xmlns:d="x"><SOAP-ENV:Body><d:ProbeMatches><d:ProbeMatch>'
          '<d:Types>dn:NetworkVideoTransmitter</d:Types><d:Scopes>onvif://www.onvif.org/type/video_encoder '
          'onvif://www.onvif.org/name/Front%20Door onvif://www.onvif.org/hardware/DS-2CD1023</d:Scopes>'
          '<d:XAddrs>http://$host:${web.port}/onvif/device_service http://[fe80::1]/onvif/device_service</d:XAddrs>'
          '</d:ProbeMatch></d:ProbeMatches></SOAP-ENV:Body></SOAP-ENV:Envelope>',
        ),
        d.address,
        d.port,
      );
    });
  }

  Future<void> stop() async {
    await web.close(force: true);
    await rtsp.close();
    udp.close();
  }

  Future<void> _web(HttpRequest q) async {
    final r = q.response;
    if (q.uri.path == '/video') {
      if (user.isNotEmpty && q.headers.value('authorization') != 'Basic ${base64.encode(utf8.encode('$user:$pass'))}') {
        r.statusCode = 401;
        r.headers.set('WWW-Authenticate', 'Basic realm="cam"');
        return r.close();
      }
      connections++;
      r.headers.contentType = ContentType.parse('multipart/x-mixed-replace; boundary=frame');
      r.bufferOutput = false;
      try {
        for (var i = 0; ; i++) {
          final p = pictures[i % pictures.length];
          r.write('--frame\r\nContent-Type: image/jpeg\r\n\r\n');
          r.add(p);
          r.write('\r\n');
          await r.flush();
          if (dropAfterFirst && connections == 1) break;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        await r.close();
      } catch (_) {}
      return;
    }
    if (q.method != 'POST') {
      r.statusCode = 404;
      return r.close();
    }
    final body = await utf8.decodeStream(q);
    final now = DateTime.now().toUtc().add(skew);
    if (body.contains('GetSystemDateAndTime')) {
      r.write(
        '<tt:UTCDateTime><tt:Time><tt:Hour>${now.hour}</tt:Hour><tt:Minute>${now.minute}</tt:Minute>'
        '<tt:Second>${now.second}</tt:Second></tt:Time><tt:Date><tt:Year>${now.year}</tt:Year>'
        '<tt:Month>${now.month}</tt:Month><tt:Day>${now.day}</tt:Day></tt:Date></tt:UTCDateTime>',
      );
    } else if (!_wsse(body, now)) {
      badLogins++;
      r.statusCode = 400;
      r.write('<env:Subcode><env:Value>ter:NotAuthorized</env:Value></env:Subcode>');
    } else if (body.contains('GetCapabilities')) {
      r.write('<tt:Media><tt:XAddr>http://10.0.0.9:${web.port}/onvif/media</tt:XAddr></tt:Media>');
    } else if (body.contains('GetProfiles')) {
      r.write('<trt:Profiles fixed="true" token="main"/><trt:Profiles token="sub" fixed="true"></trt:Profiles>');
    } else if (body.contains('GetStreamUri')) {
      final t = RegExp('<ProfileToken>(.*?)<').firstMatch(body)![1];
      r.write('<tt:Uri>rtsp://10.0.0.9:${rtsp.port}/live?profile=$t&amp;a=1</tt:Uri>');
    }
    await r.close();
  }

  bool _wsse(String x, DateTime now) {
    String? f(String t) => RegExp('<$t[^>]*>([^<]*)</$t>').firstMatch(x)?[1];
    final created = f('Created');
    if (f('Username') != user || created == null) return false;
    if (now.difference(DateTime.parse(created)).abs() > const Duration(seconds: 5)) return false;
    final bytes = [...base64.decode(f('Nonce')!), ...ascii.encode(created), ...utf8.encode(pass)];
    return base64.encode(sha1.convert(bytes).bytes) == f('Password');
  }

  void _rtsp(Socket s) {
    s.listen((data) {
      final q = latin1.decode(data);
      final line = q.split('\r\n').first.split(' ');
      final cseq = RegExp(r'CSeq: (\d+)').firstMatch(q)![1];
      if (line[0] == 'OPTIONS') {
        s.write('RTSP/1.0 200 OK\r\nCSeq: $cseq\r\nPublic: DESCRIBE, SETUP, PLAY\r\n\r\n');
        return;
      }
      String h(String v) => md5.convert(utf8.encode(v)).toString();
      final want = h('${h('$user:IP Camera:$pass')}:abc123:${h('DESCRIBE:${line[1]}')}');
      final auth = RegExp('Authorization: (.*)').firstMatch(q)?[1];
      if (user.isNotEmpty && (auth == null || !auth.contains('response="$want"'))) {
        if (auth != null) badLogins++;
        s.write(
          'RTSP/1.0 401 Unauthorized\r\nCSeq: $cseq\r\nWWW-Authenticate: Digest realm="IP Camera", nonce="abc123"\r\n\r\n',
        );
        return;
      }
      final path = Uri.parse(line[1]).path;
      s.write(
        path == '/live' || path == '/stream1'
            ? 'RTSP/1.0 200 OK\r\nCSeq: $cseq\r\nContent-Length: 5\r\n\r\nv=0\r\n'
            : 'RTSP/1.0 404 Not Found\r\nCSeq: $cseq\r\n\r\n',
      );
    }, onError: (_) {});
  }
}
