import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class WakeInfo {
  const WakeInfo(this.mac, this.broadcast);
  final String mac;
  final String broadcast;

  static WakeInfo? parse(Object? value) {
    if (value is! Map) return null;
    final mac = value['mac'];
    final broadcast = value['broadcast'];
    if (mac is! String ||
        !RegExp(r'^[0-9a-fA-F]{12}$').hasMatch(mac) ||
        mac == '000000000000' ||
        broadcast is! String ||
        InternetAddress.tryParse(broadcast)?.type != InternetAddressType.IPv4) {
      return null;
    }
    return WakeInfo(mac, broadcast);
  }

  Map<String, String> toJson() => {'mac': mac, 'broadcast': broadcast};
}

class Pc {
  const Pc(this.name, this.host, this.port);
  final String name;
  final String host;
  final int port;
  String get endpoint => '$host:$port';
  Uri get uri => Uri(scheme: 'wss', host: host, port: port, path: '/control');
}

class LinkRecord {
  const LinkRecord(this.pc, this.pin, this.token, [this.wake]);
  final Pc pc;
  final String pin;
  final String token;
  final WakeInfo? wake;

  static LinkRecord fromJson(Map<String, dynamic> json) => LinkRecord(
    Pc(json['name'] as String, json['host'] as String, json['port'] as int),
    json['pin'] as String,
    json['token'] as String,
    WakeInfo.parse(json['wake']),
  );

  Map<String, Object?> toJson() => {
    'name': pc.name,
    'host': pc.host,
    'port': pc.port,
    'pin': pin,
    'token': token,
    'wake': wake?.toJson(),
  };
}

class Controller extends ChangeNotifier {
  static const _platform = MethodChannel('pc_controller/platform');
  static const _events = EventChannel('pc_controller/events');
  static const _storage = FlutterSecureStorage();
  static const _key = 'pc-controller-links-v1';
  final Map<String, Pc> nearby = {};
  final List<LinkRecord> saved = [];
  late final StreamSubscription<dynamic> _eventSubscription;
  WebSocket? _socket;
  HttpClient? _client;
  Timer? _heartbeat;
  Timer? _reconnect;
  Pc? _target;
  int _generation = 0;
  int _attempts = 0;
  bool _disposed = false;
  bool _foreground = true;
  bool volumeButtons = false;
  bool connecting = false;
  bool connected = false;
  String? comparison;
  String? notice;
  String? powerNonce;
  String? powerAction;
  DateTime? _clipboardDeadline;
  Pc? get target => _target;

  Controller() {
    _eventSubscription = _events.receiveBroadcastStream().listen(
      _nativeEvent,
      onError: (_) {},
    );
    unawaited(_load());
    discover();
  }

  Future<void> _load() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw != null && !_disposed) {
        saved.addAll(
          (jsonDecode(raw) as List).map(
            (item) => LinkRecord.fromJson(item as Map<String, dynamic>),
          ),
        );
        _changed();
      }
    } catch (_) {
      notice = 'No se pudieron leer los equipos guardados.';
      _changed();
    }
  }

  void discover() => unawaited(_native('discover'));

  Future<void> _native(String method, [Object? arguments]) async {
    try {
      await _platform.invokeMethod<void>(method, arguments);
    } on PlatformException {
      /* Manual connection remains available. */
    } on MissingPluginException {
      /* Flutter widget tests omit native plugins. */
    }
  }

  void _nativeEvent(dynamic raw) {
    if (raw is! Map || _disposed) return;
    final name = raw['name'];
    final host = raw['host'];
    final port = raw['port'];
    switch (raw['type']) {
      case 'found' when name is String && host is String && port is int:
        nearby[name] = Pc(name, host, port);
        _changed();
      case 'lost' when name is String:
        nearby.remove(name);
        _changed();
      case 'discoveryError':
        notice = 'No se pudo buscar en la red. Puedes usar la IP del PC.';
        _changed();
      case 'volume' when connected && volumeButtons:
        media(raw['up'] == true ? 'volumeUp' : 'volumeDown');
    }
  }

  LinkRecord? _link(Pc pc) {
    for (final link in saved) {
      if (link.pc.endpoint == pc.endpoint ||
          (pc.name != pc.host && link.pc.name == pc.name)) {
        return link;
      }
    }
    return null;
  }

  bool isSaved(Pc pc) => _link(pc) != null;
  bool canWake(Pc pc) => _link(pc)?.wake != null;

  Future<void> wake(Pc pc) async {
    final wake = _link(pc)?.wake;
    if (wake == null) return;
    RawDatagramSocket? udp;
    try {
      udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      udp.broadcastEnabled = true;
      final mac = _unhex(wake.mac);
      final packet = <int>[
        ...List.filled(6, 255),
        for (var index = 0; index < 16; index++) ...mac,
      ];
      final count = udp.send(packet, InternetAddress(wake.broadcast), 9);
      if (count != packet.length) {
        throw const SocketException('Wake send failed');
      }
      notice = 'Señal de encendido enviada. Intenta conectar cuando arranque.';
    } on SocketException {
      notice = 'No se pudo enviar la señal. Revisa la conexión Wi-Fi.';
    } finally {
      udp?.close();
      _changed();
    }
  }

  Future<void> forget(Pc pc) async {
    if (_target?.endpoint == pc.endpoint) disconnect();
    final link = _link(pc);
    saved.remove(link);
    try {
      await _persist();
    } catch (_) {
      notice = 'No se pudo actualizar el almacenamiento.';
    }
    _changed();
  }

  Future<void> _persist() => _storage.write(
    key: _key,
    value: jsonEncode(saved.map((link) => link.toJson()).toList()),
  );

  Future<void> connect(Pc pc, {bool retry = false}) async {
    _close();
    final generation = ++_generation;
    _target = pc;
    if (!retry) _attempts = 0;
    connecting = true;
    notice = null;
    _changed();
    final link = _link(pc);
    X509Certificate? certificate;
    var pinMismatch = false;
    final client = HttpClient(
      context: SecurityContext(withTrustedRoots: false),
    );
    client.findProxy = (_) => 'DIRECT';
    client.connectionTimeout = const Duration(seconds: 5);
    client.badCertificateCallback = (cert, _, _) {
      certificate = cert;
      pinMismatch =
          link != null && sha256.convert(cert.der).toString() != link.pin;
      return !pinMismatch;
    };
    _client = client;
    StreamIterator<dynamic>? messages;
    try {
      final socket = await WebSocket.connect(
        pc.uri.toString(),
        customClient: client,
      ).timeout(const Duration(seconds: 8));
      if (generation != _generation) {
        await socket.close();
        return;
      }
      final fingerprint = sha256.convert(certificate!.der);
      _socket = socket;
      messages = StreamIterator<dynamic>(socket);
      if (link == null) {
        final random = Random.secure();
        final nonce = List<int>.generate(32, (_) => random.nextInt(256));
        _send({
          'v': 1,
          'type': 'pair.request',
          'name': 'Android · PC Controller',
          'nonce': _hex(nonce),
        });
        final pending = await _receive(messages, const Duration(seconds: 8));
        if (pending['type'] != 'pair.pending') {
          throw _ConnectionMessage(
            (pending['reason'] as String?) ?? 'Solicitud rechazada.',
          );
        }
        final serverNonce = _unhex(pending['nonce'] as String);
        if (serverNonce.length != 32) {
          throw const FormatException('Invalid pairing nonce');
        }
        final code = _hex(
          sha256
              .convert([...fingerprint.bytes, ...nonce, ...serverNonce])
              .bytes
              .take(8),
        );
        if (generation != _generation) return;
        comparison = List.generate(
          4,
          (index) => code.substring(index * 4, index * 4 + 4),
        ).join(' ');
        _changed();
        final decision = await _receive(messages, const Duration(seconds: 63));
        if (decision['type'] != 'pair.accepted') {
          throw const _ConnectionMessage('El PC rechazó la solicitud.');
        }
        if (generation != _generation) return;
        final record = LinkRecord(
          pc,
          fingerprint.toString(),
          decision['token'] as String,
        );
        saved.add(record);
        try {
          await _persist();
        } catch (_) {
          saved.remove(record);
          rethrow;
        }
        _send({'type': 'pair.received'});
        await messages.moveNext().timeout(const Duration(seconds: 8));
        if (generation == _generation) unawaited(connect(pc));
        return;
      }

      _send({'v': 1, 'type': 'auth', 'token': link.token});
      final ready = await _receive(messages, const Duration(seconds: 8));
      if (ready['type'] == 'auth.denied') {
        throw const _ConnectionMessage(
          'El PC retiró el acceso. Olvida el equipo y vuelve a vincularlo.',
        );
      }
      if (ready['type'] != 'ready') {
        throw const _ConnectionMessage('El PC ya tiene otro mando activo.');
      }
      if (generation != _generation) return;
      final wake = WakeInfo.parse(ready['wake']);
      if (link.pc.endpoint != pc.endpoint ||
          (wake != null &&
              (wake.mac != link.wake?.mac ||
                  wake.broadcast != link.wake?.broadcast))) {
        saved[saved.indexOf(link)] = LinkRecord(
          pc,
          link.pin,
          link.token,
          wake ?? link.wake,
        );
        await _persist();
      }
      _attempts = 0;
      connecting = false;
      connected = true;
      _heartbeat = Timer.periodic(
        const Duration(seconds: 3),
        (_) => _send({'type': 'ping'}),
      );
      _syncVolume();
      _changed();
      while (generation == _generation) {
        final message = await _receive(messages, const Duration(seconds: 12));
        if (generation != _generation) break;
        switch (message['type']) {
          case 'notice':
            notice = message['message'] as String?;
            _changed();
          case 'clipboard.text':
            final deadline = _clipboardDeadline;
            _clipboardDeadline = null;
            if (deadline == null || DateTime.now().isAfter(deadline)) break;
            final text = message['text'] as String;
            await Clipboard.setData(ClipboardData(text: text));
            notice = 'Texto del PC copiado en el teléfono.';
            _changed();
          case 'power.challenge':
            powerNonce = message['nonce'] as String;
            powerAction = message['action'] as String;
            _changed();
        }
      }
    } catch (error) {
      if (generation != _generation) return;
      if (kDebugMode) {
        debugPrint(
          'PC Controller connection: ${error.runtimeType}'
          '${error is PlatformException ? ' (${error.code})' : ''}',
        );
      }
      final wasConnected = connected;
      _close();
      notice = pinMismatch
          ? 'Cambió la identidad del PC. Revisa el equipo antes de volver a vincularlo.'
          : error is _ConnectionMessage
          ? error.text
          : 'Se perdió la conexión. Comprueba que PC Controller esté abierto en Windows.';
      if (_foreground &&
          (wasConnected || retry) &&
          !pinMismatch &&
          error is! _ConnectionMessage) {
        _attempts++;
        _reconnect = Timer(Duration(seconds: min(15, _attempts * 2)), () {
          if (!_disposed && _foreground) unawaited(connect(pc, retry: true));
        });
      }
      _changed();
    } finally {
      client.close(force: true);
      unawaited(messages?.cancel());
    }
  }

  static Future<Map<String, dynamic>> _receive(
    StreamIterator<dynamic> messages,
    Duration limit,
  ) async {
    if (!await messages.moveNext().timeout(limit)) {
      throw const SocketException('Connection closed');
    }
    return jsonDecode(messages.current as String) as Map<String, dynamic>;
  }

  static String _hex(Iterable<int> bytes) => bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join()
      .toUpperCase();
  static List<int> _unhex(String value) => [
    for (var i = 0; i < value.length; i += 2)
      int.parse(value.substring(i, i + 2), radix: 16),
  ];

  void setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    if (!value) {
      ++_generation;
      _close();
      unawaited(_native('stopDiscovery'));
      _changed();
    } else {
      discover();
      final pc = _target;
      if (pc != null && _link(pc) != null) unawaited(connect(pc));
    }
  }

  void setVolumeButtons(bool value) {
    volumeButtons = value;
    _syncVolume();
    _changed();
  }

  void _syncVolume() =>
      unawaited(_native('volume', connected && volumeButtons && _foreground));
  void disconnect() {
    ++_generation;
    _target = null;
    notice = null;
    _close();
    _changed();
  }

  void _close() {
    _heartbeat?.cancel();
    _reconnect?.cancel();
    connecting = connected = false;
    comparison = null;
    powerNonce = powerAction = null;
    _clipboardDeadline = null;
    _syncVolume();
    final socket = _socket;
    _socket = null;
    unawaited(socket?.close().then<void>((_) {}, onError: (_) {}));
    _client?.close(force: true);
    _client = null;
  }

  void _send(Map<String, Object> payload) => _socket?.add(jsonEncode(payload));
  void _control(Map<String, Object> payload) {
    if (connected) _send(payload);
  }

  void move(int dx, int dy) =>
      _control({'type': 'pointer.move', 'dx': dx, 'dy': dy});
  void scroll(int delta) =>
      _control({'type': 'pointer.scroll', 'delta': delta});
  void button(String button, [String phase = 'click']) =>
      _control({'type': 'pointer.button', 'button': button, 'phase': phase});
  void key(String key) => _control({'type': 'key', 'key': key});
  void text(String text) => _control({'type': 'text.commit', 'text': text});
  void media(String action) => _control({'type': 'media', 'action': action});
  void shortcut(String action) =>
      _control({'type': 'shortcut', 'action': action});
  void receiveClipboard() {
    if (!connected) return;
    _clipboardDeadline = DateTime.now().add(const Duration(seconds: 5));
    _control({'type': 'clipboard.read'});
  }

  Future<void> sendClipboard() async {
    final generation = _generation;
    final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    if (generation != _generation) return;
    final text = clipboard?.text ?? '';
    if (text.isEmpty || text.length > 1024) {
      notice = 'Copia primero un texto de hasta 1024 caracteres.';
      _changed();
      return;
    }
    _control({'type': 'clipboard.write', 'text': text});
  }

  void preparePower(String action) {
    notice = null;
    powerNonce = powerAction = null;
    _control({'type': 'power.prepare', 'action': action});
    _changed();
  }

  void finishPower({required bool confirmed}) {
    final nonce = powerNonce;
    powerNonce = powerAction = null;
    if (confirmed && nonce != null) {
      _control({'type': 'power.confirm', 'nonce': nonce});
    }
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _close();
    unawaited(_eventSubscription.cancel());
    super.dispose();
  }
}

class _ConnectionMessage implements Exception {
  const _ConnectionMessage(this.text);
  final String text;
}
