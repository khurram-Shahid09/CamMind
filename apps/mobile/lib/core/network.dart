import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Finds cameras on the Wi-Fi this phone is on, and works out their stream address.
/// Only private (home/office) addresses are contacted. It never guesses passwords.

enum Link { onvif, rtsp, mjpeg }

/// Something that answered like a camera.
class Found {
  Found(this.host, this.port, this.link, {this.name = '', this.service});
  final String host, name;
  final int port;
  final Link link;
  final Uri? service; // the ONVIF address

  String get title => name.isEmpty ? 'Camera at $host' : name;
}

/// A camera the person added.
class NetCamera {
  NetCamera(this.id, this.name, this.url);
  final String id, name, url; // the url may hold the login, so it is never shown as it is

  Uri get uri => Uri.parse(url);
  String get host => uri.host;
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'url': url};
  static NetCamera fromJson(Map<String, dynamic> j) => NetCamera(j['id'], j['name'], j['url']);
}

class CameraProblem implements Exception {
  const CameraProblem(this.message, {this.login = false});
  final String message;
  final bool login; // the camera wants a (different) user name and password
  @override
  String toString() => message;
}

bool isLocal(String host) {
  if (host.toLowerCase().endsWith('.local')) return true;
  final p = host.split('.').map(int.tryParse).toList();
  if (p.length != 4 || p.any((x) => x == null || x < 0 || x > 255)) return false;
  return p[0] == 10 ||
      p[0] == 127 ||
      (p[0] == 192 && p[1] == 168) ||
      (p[0] == 172 && p[1]! >= 16 && p[1]! < 32) ||
      (p[0] == 169 && p[1] == 254);
}

Uri withLogin(Uri u, String user, String pass) =>
    user.isEmpty ? u : u.replace(userInfo: '${Uri.encodeComponent(user)}:${Uri.encodeComponent(pass)}');

(String, String) loginOf(Uri u) {
  final i = u.userInfo.indexOf(':');
  if (u.userInfo.isEmpty) return ('', '');
  return i < 0
      ? (Uri.decodeComponent(u.userInfo), '')
      : (Uri.decodeComponent(u.userInfo.substring(0, i)), Uri.decodeComponent(u.userInfo.substring(i + 1)));
}

abstract class Network {
  /// Cameras as they are found; [progress] goes from 0 to 1.
  Stream<Found> scan(void Function(double progress) progress);

  /// The working stream address, login included. Throws [CameraProblem].
  Future<Uri> connect(Found camera, String user, String pass);

  /// Checks an address typed by hand.
  Future<Uri> check(Uri address);
}

class LocalNetwork implements Network {
  LocalNetwork({this.hosts, this.probeTo, this.ports = const [554, 8554, 8080, 81]});

  /// Set in tests; otherwise the 254 addresses around this phone.
  final List<String>? hosts;
  final (String, int)? probeTo;
  final List<int> ports;

  static const _wait = Duration(milliseconds: 700);

  @override
  Stream<Found> scan(void Function(double) progress) {
    final out = StreamController<Found>();
    var stopped = false;
    out.onCancel = () => stopped = true;
    () async {
      try {
        final mine = hosts == null ? await _wifi() : <InternetAddress>[];
        if (hosts == null && mine.isEmpty) {
          throw const CameraProblem('Connect this phone to Wi-Fi first. The cameras must be on the same Wi-Fi.');
        }
        final seen = <String>{};
        void found(Found f) {
          if (!stopped && seen.add(f.host)) out.add(f);
        }

        // Cameras that announce themselves come first: they also tell their name.
        await _discover(mine.firstOrNull, found);
        progress(.2);
        final targets = [
          for (final h in hosts ?? [for (final m in mine) ..._neighbours(m.address)])
            for (final p in ports) (h, p),
        ];
        var next = 0, done = 0;
        await Future.wait([
          for (var i = 0; i < 48; i++)
            () async {
              while (next < targets.length && !stopped) {
                final (host, port) = targets[next++];
                if (!seen.contains(host)) {
                  final f = await _knock(host, port);
                  if (f != null) found(f);
                }
                progress(.2 + .8 * ++done / targets.length);
              }
            }(),
        ]);
      } catch (e, s) {
        if (!stopped) out.addError(e, s);
      }
      await out.close();
    }();
    return out.stream;
  }

  static Future<List<InternetAddress>> _wifi() async {
    final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
    // Mobile data and VPNs also use private addresses; they are not the home network.
    final skip = RegExp(r'rmnet|ccmni|tun|ppp|dummy|clat|v4-|pdp|virtual|vethernet|docker|wsl', caseSensitive: false);
    return [
      for (final i in all)
        if (!skip.hasMatch(i.name))
          for (final a in i.addresses)
            if (!a.isLoopback && !a.isLinkLocal && isLocal(a.address)) a,
    ];
  }

  static List<String> _neighbours(String me) {
    final base = me.substring(0, me.lastIndexOf('.'));
    return [
      for (var i = 1; i < 255; i++)
        if ('$base.$i' != me) '$base.$i',
    ];
  }

  /// WS-Discovery, the way ONVIF cameras announce themselves.
  Future<void> _discover(InternetAddress? from, void Function(Found) found) async {
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(from ?? InternetAddress.anyIPv4, 0);
      if (from != null) {
        try {
          final option = Platform.isWindows ? 9 : 32; // IP_MULTICAST_IF
          socket.setRawOption(RawSocketOption(RawSocketOption.levelIPv4, option, from.rawAddress));
        } catch (_) {} // the system's own choice is usually right
      }
      final s = socket;
      s.listen((event) {
        if (event != RawSocketEvent.read) return;
        for (Datagram? d = s.receive(); d != null; d = s.receive()) {
          final f = readProbeMatch(utf8.decode(d.data, allowMalformed: true), d.address.address);
          if (f != null) found(f);
        }
      });
      final (host, port) = probeTo ?? ('239.255.255.250', 3702);
      for (var i = 0; i < 2; i++) {
        s.send(utf8.encode(_probe()), InternetAddress(host), port);
        await Future<void>.delayed(Duration(milliseconds: i == 0 ? 400 : 1600));
      }
    } on SocketException {
      // Some networks block this. The address check below still runs.
    } finally {
      socket?.close();
    }
  }

  static String _probe() {
    final r = Random.secure();
    String hex(int n) => [for (var i = 0; i < n; i++) r.nextInt(16).toRadixString(16)].join();
    return '<?xml version="1.0" encoding="UTF-8"?>'
        '<e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope" '
        'xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing" '
        'xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery" '
        'xmlns:dn="http://www.onvif.org/ver10/network/wsdl"><e:Header>'
        '<w:MessageID>uuid:${hex(8)}-${hex(4)}-4${hex(3)}-a${hex(3)}-${hex(12)}</w:MessageID>'
        '<w:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To>'
        '<w:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action></e:Header>'
        '<e:Body><d:Probe><d:Types>dn:NetworkVideoTransmitter</d:Types></d:Probe></e:Body></e:Envelope>';
  }

  /// Printers and TVs answer too, so only ONVIF video devices count.
  static Found? readProbeMatch(String xml, String from) {
    if (!xml.contains('NetworkVideoTransmitter') && !xml.contains('onvif://')) return null;
    final services = (_tag(xml, 'XAddrs') ?? '').split(RegExp(r'\s+')).map(Uri.tryParse).whereType<Uri>();
    // Use only the address on the machine that answered.
    final service = services.where((u) => u.host == from).firstOrNull;
    if (service == null) return null;
    final scopes = _tag(xml, 'Scopes') ?? '';
    String scope(String key) {
      final v = RegExp('onvif://www\\.onvif\\.org/$key/(\\S+)').firstMatch(scopes)?[1] ?? '';
      try {
        return Uri.decodeComponent(v).replaceAll('_', ' ').trim();
      } catch (_) {
        return v;
      }
    }

    final name = scope('name'), hardware = scope('hardware');
    return Found(
      from,
      service.hasPort ? service.port : 80,
      Link.onvif,
      name: name.contains(hardware) ? name : '$name $hardware'.trim(),
      service: service,
    );
  }

  /// Is there a camera stream behind this port?
  static Future<Found?> _knock(String host, int port) async {
    Socket? s;
    try {
      s = await Socket.connect(host, port, timeout: _wait);
      final isWeb = port == 8080 || port == 81 || port == 80;
      if (!isWeb) {
        s.write('OPTIONS rtsp://$host:$port/ RTSP/1.0\r\nCSeq: 1\r\nUser-Agent: CamMind\r\n\r\n');
        final head = latin1.decode(await s.first.timeout(const Duration(seconds: 2)));
        return head.startsWith('RTSP/') ? Found(host, port, Link.rtsp) : null;
      }
    } catch (_) {
      return null;
    } finally {
      s?.destroy();
    }
    // Phones running a camera app, and ESP32 cameras, send plain JPEG pictures over the web.
    for (final path in mjpegPaths) {
      final code = await _webStream(Uri.parse('http://$host:$port$path'));
      if (code == 200 || code == 401) return Found(host, port, Link.mjpeg);
    }
    return null;
  }

  static const mjpegPaths = ['/video', '/stream', '/mjpegfeed'];

  /// 200 if this address really is a live JPEG stream, 401 if it wants a login, 0 otherwise.
  static Future<int> _webStream(Uri u) async {
    final client = webClient(u);
    try {
      final r = await (await client.getUrl(u.replace(userInfo: ''))).close().timeout(const Duration(seconds: 4));
      if (r.statusCode == 401) return 401;
      return r.statusCode == 200 && r.headers.contentType?.primaryType == 'multipart' ? 200 : 0;
    } catch (_) {
      return 0;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<Uri> connect(Found c, String user, String pass) async {
    if (c.link == Link.onvif) {
      try {
        final u = await Onvif(c.service!, user, pass).streamUri();
        // Behind some routers the camera reports an old address; the one that answered is right.
        return check(withLogin(u.replace(host: c.host), user, pass));
      } on CameraProblem catch (e) {
        if (e.login) rethrow; // Asking again elsewhere could lock the account.
      } catch (_) {}
      return _tryPaths(c.host, 554, user, pass);
    }
    if (c.link == Link.rtsp) return _tryPaths(c.host, c.port, user, pass);
    for (final path in mjpegPaths) {
      final u = withLogin(Uri.parse('http://${c.host}:${c.port}$path'), user, pass);
      final code = await _webStream(u);
      if (code == 200) return u;
      if (code == 401) throw _login(user);
    }
    throw const CameraProblem('The camera stopped answering.');
  }

  /// Stream paths used by common makers, smaller stream first where there is one.
  static const rtspPaths = [
    '/Streaming/Channels/102', '/cam/realmonitor?channel=1&subtype=1', '/stream2', '/h264.sdp', //
    '/h264_ulaw.sdp', '/live/ch00_1', '/live/ch00_0', '/live/ch0', '/ch0_1.h264', '/stream1', '/live', //
    '/onvif1', '/11', '/12', '/',
  ];

  static Future<Uri> _tryPaths(String host, int port, String user, String pass) async {
    for (final p in rtspPaths) {
      final u = withLogin(Uri.parse('rtsp://$host:$port$p'), user, pass);
      final code = await rtspDescribe(u);
      if (code == 200) return u;
      if (code == 401 || code == 403) throw _login(user); // one try only
    }
    throw const CameraProblem(
      'The camera answered, but its stream has an unusual address. Look it up in the camera\'s manual and use "Add by address".',
    );
  }

  static CameraProblem _login(String user) => CameraProblem(
    user.isEmpty
        ? 'This camera needs its user name and password.'
        : 'The camera did not accept this user name and password.',
    login: true,
  );

  @override
  Future<Uri> check(Uri u) async {
    if (!isLocal(u.host)) {
      throw const CameraProblem('Use the address of a camera on your own network, such as 192.168.1.20.');
    }
    final (user, _) = loginOf(u);
    final int code;
    if (u.scheme == 'rtsp') {
      code = await rtspDescribe(u);
    } else if (u.scheme == 'http') {
      code = await _webStream(u);
    } else {
      throw const CameraProblem('The address must start with rtsp:// or http://');
    }
    if (code == 200) return u;
    if (code == 401 || code == 403) throw _login(user);
    throw const CameraProblem('No live video at this address.');
  }

  /// RTSP DESCRIBE, with Digest or Basic login. Returns the status code.
  static Future<int> rtspDescribe(Uri u) async {
    final (user, pass) = loginOf(u);
    final port = u.hasPort ? u.port : 554;
    final plain = u.replace(userInfo: '', port: port).toString();
    Socket? s;
    try {
      s = await Socket.connect(u.host, port, timeout: const Duration(seconds: 3));
      final replies = StreamIterator(s);
      Future<String> ask(int n, String auth) async {
        s!.write('DESCRIBE $plain RTSP/1.0\r\nCSeq: $n\r\nUser-Agent: CamMind\r\nAccept: application/sdp\r\n$auth\r\n');
        var got = '';
        while (!got.contains('\r\n\r\n')) {
          if (!await replies.moveNext().timeout(const Duration(seconds: 5))) break;
          got += latin1.decode(replies.current);
        }
        return got;
      }

      int code(String r) => int.tryParse(RegExp(r'^RTSP/\d\.\d (\d+)').firstMatch(r)?[1] ?? '') ?? 0;
      final first = await ask(1, '');
      if (code(first) != 401 || user.isEmpty) return code(first);
      final auth = authorize(first, 'DESCRIBE', plain, user, pass);
      if (auth == null) return 401;
      // Any body of the first answer would confuse the second read, so skip to the last status line.
      final second = await ask(2, 'Authorization: $auth\r\n');
      final at = second.lastIndexOf('RTSP/');
      return code(at < 0 ? '' : second.substring(at));
    } on SocketException {
      throw const CameraProblem('The camera does not answer. Check that it is on and on this Wi-Fi.');
    } on TimeoutException {
      throw const CameraProblem('The camera took too long to answer.');
    } finally {
      s?.destroy();
    }
  }

  static String? authorize(String reply, String method, String uri, String user, String pass) {
    final digest = RegExp(r'WWW-Authenticate:\s*Digest\s+(.*)', caseSensitive: false).firstMatch(reply)?[1];
    if (digest != null) {
      String? part(String k) => RegExp('\\b$k="?([^",]+)"?', caseSensitive: false).firstMatch(digest)?[1];
      String h(String x) => md5.convert(utf8.encode(x)).toString();
      final realm = part('realm') ?? '', nonce = part('nonce') ?? '';
      final a1 = h('$user:$realm:$pass'), a2 = h('$method:$uri');
      final qop = RegExp('qop="?[^"]*\\bauth\\b').hasMatch(digest);
      const nc = '00000001', cnonce = 'c0ffee12';
      final response = qop ? h('$a1:$nonce:$nc:$cnonce:auth:$a2') : h('$a1:$nonce:$a2');
      return 'Digest username="$user", realm="$realm", nonce="$nonce", uri="$uri", response="$response"'
          '${qop ? ', qop=auth, nc=$nc, cnonce="$cnonce"' : ''}';
    }
    if (reply.toLowerCase().contains('www-authenticate: basic')) {
      return 'Basic ${base64.encode(utf8.encode('$user:$pass'))}';
    }
    return null;
  }
}

String? _tag(String xml, String name) => RegExp(
  '<(?:\\w+:)?$name(?:\\s[^>]*)?>([^<]*)</(?:\\w+:)?$name>',
).firstMatch(xml)?[1]?.trim().replaceAll('&amp;', '&');

/// An HTTP client that logs in to the camera with the login inside [u].
HttpClient webClient(Uri u) {
  final (user, pass) = loginOf(u);
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  if (user.isNotEmpty) {
    var tried = false;
    client.authenticate = (url, scheme, realm) async {
      if (tried) return false;
      tried = true;
      client.addCredentials(
        url,
        realm ?? '',
        scheme.toLowerCase() == 'digest'
            ? HttpClientDigestCredentials(user, pass)
            : HttpClientBasicCredentials(user, pass),
      );
      return true;
    };
  }
  return client;
}

/// The three ONVIF calls needed to learn a stream address.
class Onvif {
  Onvif(this.device, this.user, this.pass);
  final Uri device;
  final String user, pass;
  Duration _skew = Duration.zero;

  Future<Uri> streamUri() async {
    // Cameras refuse logins stamped with a time far from their own clock.
    try {
      final now = await _call(
        device,
        '<GetSystemDateAndTime xmlns="http://www.onvif.org/ver10/device/wsdl"/>',
        login: false,
      );
      final utc = RegExp(r'UTCDateTime>(.*?)</(?:\w+:)?UTCDateTime', dotAll: true).firstMatch(now)?[1];
      if (utc != null) {
        int n(String t) => int.parse(_tag(utc, t)!);
        final theirs = DateTime.utc(n('Year'), n('Month'), n('Day'), n('Hour'), n('Minute'), n('Second'));
        _skew = theirs.difference(DateTime.now().toUtc());
      }
    } on CameraProblem {
      rethrow;
    } catch (_) {}

    var media = device;
    try {
      final caps = await _call(
        device,
        '<GetCapabilities xmlns="http://www.onvif.org/ver10/device/wsdl"><Category>Media</Category></GetCapabilities>',
      );
      final x = RegExp(r'<(?:\w+:)?Media\b.*?XAddr>([^<]+)<', dotAll: true).firstMatch(caps)?[1];
      final found = Uri.tryParse(x?.trim() ?? '');
      if (found != null && found.hasScheme) media = found.replace(host: device.host);
    } on CameraProblem catch (e) {
      if (e.login) rethrow;
    }

    final profiles = await _call(media, '<GetProfiles xmlns="http://www.onvif.org/ver10/media/wsdl"/>');
    final tokens = [for (final m in RegExp(r'<(?:\w+:)?Profiles\b[^>]*?\btoken="([^"]+)"').allMatches(profiles)) m[1]!];
    if (tokens.isEmpty) throw const CameraProblem('The camera lists no video streams.');
    // The second one is the smaller stream: lighter for the phone, and the detector does not need more.
    final token = tokens.length > 1 ? tokens[1] : tokens[0];
    final reply = await _call(
      media,
      '<GetStreamUri xmlns="http://www.onvif.org/ver10/media/wsdl"><StreamSetup>'
      '<Stream xmlns="http://www.onvif.org/ver10/schema">RTP-Unicast</Stream>'
      '<Transport xmlns="http://www.onvif.org/ver10/schema"><Protocol>RTSP</Protocol></Transport>'
      '</StreamSetup><ProfileToken>$token</ProfileToken></GetStreamUri>',
    );
    final uri = Uri.tryParse(_tag(reply, 'Uri') ?? '');
    if (uri == null || uri.scheme != 'rtsp') throw const CameraProblem('The camera gave no stream address.');
    return uri;
  }

  Future<String> _call(Uri to, String body, {bool login = true}) async {
    final client = webClient(withLogin(to, user, pass));
    try {
      final q = await client.postUrl(to);
      q.headers.set('Content-Type', 'application/soap+xml; charset=utf-8');
      q.add(
        utf8.encode(
          '<?xml version="1.0" encoding="UTF-8"?><s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope">'
          '<s:Header>${login && user.isNotEmpty ? token(user, pass, DateTime.now().toUtc().add(_skew)) : ''}</s:Header>'
          '<s:Body>$body</s:Body></s:Envelope>',
        ),
      );
      final r = await q.close().timeout(const Duration(seconds: 6));
      final text = await r
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(const Duration(seconds: 6));
      if (r.statusCode == 401 || text.contains('NotAuthorized') || text.contains('FailedAuthentication')) {
        throw LocalNetwork._login(user);
      }
      if (r.statusCode >= 400) throw CameraProblem('The camera answered with error ${r.statusCode}.');
      return text;
    } on SocketException {
      throw const CameraProblem('The camera does not answer. Check that it is on and on this Wi-Fi.');
    } on TimeoutException {
      throw const CameraProblem('The camera took too long to answer.');
    } finally {
      client.close(force: true);
    }
  }

  /// WS-Security: the password itself is never sent, only SHA1(nonce + time + password).
  static String token(String user, String pass, DateTime at, {Uint8List? nonce}) {
    final r = Random.secure();
    final n = nonce ?? Uint8List.fromList([for (var i = 0; i < 16; i++) r.nextInt(256)]);
    final created = '${at.toIso8601String().split('.').first}Z';
    final digest = base64.encode(sha1.convert([...n, ...utf8.encode(created), ...utf8.encode(pass)]).bytes);
    const ns = 'http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss';
    final name = const HtmlEscape().convert(user);
    return '<Security xmlns="$ns-wssecurity-secext-1.0.xsd"><UsernameToken><Username>$name</Username>'
        '<Password Type="$ns-username-token-profile-1.0#PasswordDigest">$digest</Password>'
        '<Nonce EncodingType="$ns-soap-message-security-1.0#Base64Binary">${base64.encode(n)}</Nonce>'
        '<Created xmlns="$ns-wssecurity-utility-1.0.xsd">$created</Created></UsernameToken></Security>';
  }
}
