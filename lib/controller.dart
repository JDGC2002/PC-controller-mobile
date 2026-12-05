import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'clipboard_images.dart';
import 'screen_preview.dart';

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
  const Pc(this.name, this.host, this.port, {this.identity});
  final String name;
  final String host;
  final int port;
  final String? identity;
  String get endpoint => '$host:$port';
  Uri get uri => Uri(scheme: 'wss', host: host, port: port, path: '/control');

  static Pc? parseAddress(String value) {
    final uri = Uri.tryParse('wss://${value.trim()}');
    if (uri == null ||
        uri.host.isEmpty ||
        uri.path.isNotEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      return null;
    }
    return Pc(uri.host, uri.host, uri.hasPort ? uri.port : 45873);
  }
}

enum RouteType { lan, vpn }

class PcRoute {
  const PcRoute(this.type, this.host, this.port);
  final RouteType type;
  final String host;
  final int port;
  String get endpoint => '$host:$port';

  static bool isTailscale(String host) {
    final address = InternetAddress.tryParse(host);
    if (address?.type != InternetAddressType.IPv4) return false;
    final bytes = address!.rawAddress;
    return bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127;
  }

  factory PcRoute.fromJson(Map<String, dynamic> json) {
    final host = json['host'] as String;
    final port = json['port'] as int;
    final type = switch (json['type']) {
      'lan' => RouteType.lan,
      'vpn' when isTailscale(host) => RouteType.vpn,
      _ => throw const FormatException('Invalid route type'),
    };
    if (host.isEmpty || port < 1 || port > 65535) {
      throw const FormatException('Invalid route address');
    }
    return PcRoute(type, host, port);
  }

  Map<String, Object> toJson() => {
    'type': type.name,
    'host': host,
    'port': port,
  };
}

class LinkRecord {
  const LinkRecord(this.name, this.pin, this.token, this.routes, [this.wake]);
  final String name;
  final String pin;
  final String token;
  final List<PcRoute> routes;
  final WakeInfo? wake;
  String get identity => '$pin:$token';
  Pc get pc =>
      Pc(name, routes.first.host, routes.first.port, identity: identity);

  static LinkRecord fromJson(Map<String, dynamic> json) => LinkRecord(
    json['name'] as String,
    _pin(json),
    json['token'] as String,
    (json['routes'] as List)
        .map((route) => PcRoute.fromJson(route as Map<String, dynamic>))
        .toList(growable: false),
    WakeInfo.parse(json['wake']),
  );

  static String _pin(Map<String, dynamic> json) {
    final value = (json['pin'] as String).toLowerCase();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(value)) {
      throw const FormatException('Invalid pinned identity');
    }
    return value;
  }

  static List<LinkRecord> migrate(String raw) {
    final records = <String, LinkRecord>{};
    for (final item in jsonDecode(raw) as List) {
      final json = item as Map<String, dynamic>;
      final pin = _pin(json);
      final token = json['token'] as String;
      final route = PcRoute(
        RouteType.lan,
        json['host'] as String,
        json['port'] as int,
      );
      final previous = records['$pin:$token'];
      records['$pin:$token'] = LinkRecord(
        previous?.name ?? json['name'] as String,
        pin,
        token,
        [
          ...?previous?.routes,
          if (previous?.routes.any((item) => item.endpoint == route.endpoint) !=
              true)
            route,
        ],
        previous?.wake ?? WakeInfo.parse(json['wake']),
      );
    }
    return records.values.toList();
  }

  Map<String, Object?> toJson() => {
    'name': name,
    'pin': pin,
    'token': token,
    'routes': routes.map((route) => route.toJson()).toList(),
    'wake': wake?.toJson(),
  };

  LinkRecord withVerifiedRoute(
    PcRoute route,
    Iterable<LinkRecord> aliases,
    String observedName,
    WakeInfo? localWake,
  ) {
    final paths = <String, PcRoute>{
      route.endpoint: route,
      for (final other in routes)
        if (other.endpoint != route.endpoint) other.endpoint: other,
    };
    final sameIdentity = aliases.where((alias) => alias.pin == pin);
    for (final alias in sameIdentity) {
      for (final other in alias.routes) {
        paths.putIfAbsent(other.endpoint, () => other);
      }
    }
    return LinkRecord(
      observedName == route.host ? name : observedName,
      pin,
      token,
      paths.values.toList(),
      (route.type == RouteType.lan ? localWake : null) ??
          wake ??
          sameIdentity.map((alias) => alias.wake).nonNulls.firstOrNull,
    );
  }
}

class Controller extends ChangeNotifier {
  static const _platform = MethodChannel('pc_controller/platform');
  static const _events = EventChannel('pc_controller/events');
  static const _storage = FlutterSecureStorage();
  static const _key = 'pc-controller-links-v2';
  static const _legacyKey = 'pc-controller-links-v1';
  static const _installationKey = 'pc-controller-installation-v1';
  final Map<String, Pc> nearby = {};
  final List<LinkRecord> saved = [];
  final screenPreview = ScreenPreview();
  final _leftHolders = <Object>{};
  bool get leftHeld => _leftHolders.isNotEmpty;
  late final StreamSubscription<dynamic> _eventSubscription;
  WebSocket? _socket;
  HttpClient? _client;
  Timer? _heartbeat;
  Timer? _reconnect;
  Timer? _networkReconnect;
  Timer? _powerExpiry;
  late final Future<void> _loaded;
  String? _installationId;
  Future<void> _mutations = Future<void>.value();
  bool _storageReadable = true;
  Pc? _target;
  PcRoute? _routeToAdd;
  bool _retryBlocked = false;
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
  String? _pendingPowerAction;
  bool? powerEnabled;
  bool privateRoutes = false;
  RouteType? activeRoute;
  DateTime? _clipboardDeadline;
  ClipboardImages? _clipboardImages;
  bool get supportsClipboardImages =>
      defaultTargetPlatform == TargetPlatform.android;
  bool get hasClipboardImages => _clipboardImages != null;
  bool get clipboardImageBusy => _clipboardImages?.busy == true;
  Pc? get target => _target;
  int get sessionGeneration => _generation;
  bool get powerPending => _pendingPowerAction != null;

  Controller() {
    _eventSubscription = _events.receiveBroadcastStream().listen(
      _nativeEvent,
      onError: (_) {},
    );
    _loaded = _load();
    discover();
  }

  Future<void> _load() async {
    try {
      var raw = await _storage.read(key: _key);
      List<LinkRecord> read(String input) =>
          (jsonDecode(input) as List).map((item) {
            final record = LinkRecord.fromJson(item as Map<String, dynamic>);
            if (record.routes.isEmpty)
              throw const FormatException('Missing routes');
            return record;
          }).toList();
      List<LinkRecord>? records;
      if (raw != null) {
        try {
          records = read(raw);
        } on FormatException {
          // Try the legacy value if verification of a previous migration failed.
        } on TypeError {
          // Try the legacy value if verification of a previous migration failed.
        }
      }
      if (records != null) {
        try {
          await _storage.delete(key: _legacyKey);
        } catch (_) {
          // The verified replacement is already authoritative.
        }
      } else {
        final legacy = await _storage.read(key: _legacyKey);
        if (legacy != null) {
          records = LinkRecord.migrate(legacy);
          raw = _encode(records);
          try {
            await _storage.write(key: _key, value: raw);
            final verified = await _storage.read(key: _key);
            if (verified != raw) {
              throw StateError('Migration could not be verified');
            }
            records = read(verified!);
            await _storage.delete(key: _legacyKey);
          } catch (_) {
            notice = 'Los vínculos siguen disponibles. Se reintentará la migración al abrir la app.';
          }
        } else if (raw != null) {
          throw const FormatException('Invalid secure store');
        }
      }
      if (!_disposed && records != null) saved.addAll(records);
    } catch (_) {
      _storageReadable = false;
      notice = 'No se pudieron leer los equipos guardados.';
    }
    if (_storageReadable) {
      try {
        final existing = await _storage.read(key: _installationKey);
        if (existing != null &&
            RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(existing)) {
          _installationId = existing;
        } else {
          final random = Random.secure();
          final id = _hex(List<int>.generate(16, (_) => random.nextInt(256)));
          await _storage.write(key: _installationKey, value: id);
          _installationId = id;
        }
      } catch (_) {
        // A phone without an installation ID can still use its existing link.
      }
    }
    _changed();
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
        notice = defaultTargetPlatform == TargetPlatform.iOS
            ? 'Revisa que PC Controller tenga permiso de Red local en Ajustes. También puedes usar la IP del PC.'
            : 'No se pudo buscar en la red. Puedes usar la IP del PC.';
        _changed();
      case 'volume' when connected && volumeButtons:
        media(raw['up'] == true ? 'volumeUp' : 'volumeDown');
      case 'network':
        _networkChanged();
    }
  }

  LinkRecord? _link(Pc pc) {
    if (pc.identity == null) return null;
    for (final link in saved) {
      if (link.identity == pc.identity) return link;
    }
    return null;
  }

  bool isSaved(Pc pc) => _link(pc) != null;
  PcRoute? privateRoute(Pc pc) =>
      _link(pc)?.routes
          .where((route) => route.type == RouteType.vpn)
          .firstOrNull;
  bool canWake(Pc pc) =>
      defaultTargetPlatform == TargetPlatform.android &&
      _link(pc)?.wake != null;
  bool hasSavedEndpoint(Pc pc) => saved.any(
    (link) => link.routes.any((route) => route.endpoint == pc.endpoint),
  );

  Future<void> wake(Pc pc) async {
    if (!canWake(pc)) return;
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

  Future<void> forget(Pc pc) => _mutate(() async {
    await _loaded;
    final link = _link(pc);
    if (link == null) return;
    if (_target?.identity == link.identity) disconnect();
    final index = saved.indexOf(link);
    saved.removeAt(index);
    try {
      await _persist();
    } catch (_) {
      saved.insert(index, link);
      notice = 'No se pudo quitar el vínculo del almacenamiento.';
    }
    _changed();
  });

  static String _encode(List<LinkRecord> links) =>
      jsonEncode(links.map((link) => link.toJson()).toList());

  Future<T> _mutate<T>(Future<T> Function() operation) {
    final result = _mutations.then((_) => operation());
    _mutations = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _persist() {
    if (!_storageReadable)
      return Future.error(StateError('Storage unavailable'));
    return _storage.write(key: _key, value: _encode(saved));
  }

  Future<void> addPrivateAddress(Pc pc, Pc address) async {
    await _loaded;
    if (_link(pc) == null || !PcRoute.isTailscale(address.host)) return;
    await _connect(
      pc,
      added: PcRoute(RouteType.vpn, address.host, address.port),
    );
  }

  Future<void> connect(Pc pc, {bool retry = false}) =>
      _connect(pc, retry: retry);

  Future<void> _connect(Pc pc, {bool retry = false, PcRoute? added}) async {
    if (_disposed || !_foreground) return;
    final generation = ++_generation;
    _close();
    _target = pc;
    _routeToAdd = added;
    _retryBlocked = false;
    if (!retry) _attempts = 0;
    connecting = true;
    notice = null;
    _changed();

    try {
      await _loaded;
      if (generation != _generation) return;
      if (!_storageReadable) {
        throw const _ConnectionMessage(
          'El almacenamiento seguro no está disponible. Vuelve a abrir la app.',
        );
      }
      final link = _link(pc);
      final requested = PcRoute(
        PcRoute.isTailscale(pc.host) ? RouteType.vpn : RouteType.lan,
        pc.host,
        pc.port,
      );
      final routes = added != null ? [added] : link?.routes ?? [requested];
      final clock = Stopwatch()..start();
      const budget = Duration(seconds: 14);
      for (var index = 0; index < routes.length; index++) {
        final route = routes[index];
        final remaining = budget - clock.elapsed;
        if (remaining <= Duration.zero) break;
        final allowance = remaining ~/ (routes.length - index);
        try {
          await _tryRoute(
            pc,
            route,
            link,
            generation,
            allowance,
            explicitVpn: added != null,
          );
          return;
        } on _RouteUnavailable {
          if (generation != _generation) return;
          if (connected) rethrow;
        }
      }
      throw const _RouteUnavailable();
    } catch (error) {
      if (generation != _generation) return;
      if (kDebugMode)
        debugPrint('PC Controller connection: ${error.runtimeType}');
      final wasConnected = connected;
      _close();
      if (error is _ConnectionMessage) {
        notice = error.text;
        _retryBlocked = !error.retryOnNetwork;
      } else {
        notice = added != null
            ? 'No se pudo contactar con la dirección privada. Comprueba Tailscale y el puerto.'
            : 'No hay una ruta disponible. Comprueba PC Controller en Windows y la red.';
      }
      if (_foreground &&
          added == null &&
          (wasConnected || retry) &&
          (error is _RouteUnavailable ||
              error is _ConnectionMessage && error.retryOnNetwork) &&
          _attempts < 3) {
        _attempts++;
        _reconnect = Timer(Duration(seconds: _attempts * 2), () {
          if (generation == _generation && _foreground) {
            unawaited(_connect(_target ?? pc, retry: true));
          }
        });
      }
      _changed();
    }
  }

  Future<void> _tryRoute(
    Pc pc,
    PcRoute route,
    LinkRecord? selected,
    int generation,
    Duration limit, {
    required bool explicitVpn,
  }) async {
    final clock = Stopwatch()..start();
    final excluded = <String>{};
    // A migrated identity can have more than one credential. Only try exact-pin siblings.
    while (true) {
      X509Certificate? certificate;
      var pinMismatch = false;
      final knownAtEndpoint = saved
          .where(
            (link) => link.routes.any(
              (candidate) => candidate.endpoint == route.endpoint,
            ),
          )
          .toList();
      final client = HttpClient(
        context: SecurityContext(withTrustedRoots: false),
      );
      client.findProxy = (_) => 'DIRECT';
      client.connectionTimeout = limit;
      client.badCertificateCallback = (cert, _, _) {
        if (generation != _generation) return false;
        certificate = cert;
        final pin = sha256.convert(cert.der).toString();
        pinMismatch = selected != null
            ? pin != selected.pin
            : knownAtEndpoint.isNotEmpty &&
                  !knownAtEndpoint.any((link) => link.pin == pin);
        return !pinMismatch;
      };
      _client = client;
      StreamIterator<dynamic>? messages;
      WebSocket? socket;
      var readyReceived = false;
      try {
        final remaining = limit - clock.elapsed;
        if (remaining <= Duration.zero) {
          if (excluded.isNotEmpty) throw const _Revoked();
          throw const _RouteUnavailable();
        }
        socket =
            await WebSocket.connect(
              Pc(pc.name, route.host, route.port).uri.toString(),
              customClient: client,
            ).timeout(
              remaining,
              onTimeout: () {
                client.close(force: true);
                throw const _RouteUnavailable();
              },
            );
        if (generation != _generation) return;
        if (certificate == null)
          throw const FormatException('Missing server certificate');
        final fingerprint = sha256.convert(certificate!.der);
        final pin = fingerprint.toString();
        final candidates = [
          if (selected != null && selected.pin == pin) selected,
          ...saved.where(
            (link) => link.pin == pin && link.identity != selected?.identity,
          ),
        ];
        final link = candidates
            .where((item) => !excluded.contains(item.identity))
            .firstOrNull;
        _socket = socket;
        messages = StreamIterator<dynamic>(socket);
        if (link == null) {
          if (excluded.isNotEmpty) throw const _Revoked();
          if (explicitVpn || PcRoute.isTailscale(route.host)) {
            throw const _ConnectionMessage(
              'Vincula el PC en la red local antes de usar una dirección privada.',
            );
          }
          await _pair(pc, route, fingerprint, messages, generation);
          return;
        }

        _target = link.pc;
        _send({
          'v': 1,
          'type': 'auth',
          'token': link.token,
          'installationId': ?_installationId,
        });
        final ready = await _receive(messages, limit - clock.elapsed);
        if (generation != _generation) return;
        switch (ready['type']) {
          case 'auth.denied':
            excluded.add(link.identity);
            if (candidates.every((item) => excluded.contains(item.identity))) {
              throw const _Revoked();
            }
            continue;
          case 'busy':
            throw const _ConnectionMessage(
              'El PC ya tiene otro mando activo.',
              retryOnNetwork: true,
            );
          case 'ready':
            break;
          default:
            throw const _ConnectionMessage('El PC rechazó la conexión.');
        }
        readyReceived = true;
        final capabilities = ready['capabilities'];
        privateRoutes =
            capabilities is Map && capabilities['privateRoutes'] == true;
        final actualRoute = switch (ready['route']) {
          'lan' => RouteType.lan,
          'vpn' => RouteType.vpn,
          _ => null,
        };
        if (route.type == RouteType.vpn &&
            (!privateRoutes || actualRoute != RouteType.vpn)) {
          throw const _ConnectionMessage(
            'Windows no autorizó esta dirección como ruta privada. Revisa su configuración.',
          );
        }
        activeRoute = actualRoute;
        powerEnabled = capabilities is Map && capabilities['power'] == true
            ? ready['powerEnabled'] == true
            : null;
        final routeUsed = actualRoute ?? RouteType.lan;
        final wake = routeUsed == RouteType.lan
            ? WakeInfo.parse(ready['wake'])
            : null;
        final updated = await _rememberRoute(
          link,
          PcRoute(routeUsed, route.host, route.port),
          wake,
          pc.name,
          generation,
          strict: explicitVpn,
        );
        if (generation != _generation) return;
        _target = updated.pc;
        _routeToAdd = null;
        _attempts = 0;
        connecting = false;
        connected = true;
        final clipboardKey = ready['clipboardImageKey'];
        if (supportsClipboardImages &&
            clipboardKey is String &&
            RegExp(r'^[A-F0-9]{64}$').hasMatch(clipboardKey)) {
          _clipboardImages = ClipboardImages(
            Pc(pc.name, route.host, route.port).uri,
            pin,
            clipboardKey,
          );
        }
        if (capabilities is Map && capabilities['preview'] == true) {
          screenPreview.configure(
            Pc(pc.name, route.host, route.port).uri,
            pin,
            monitor: capabilities['monitor'] == true,
            adaptive: capabilities['enhancedMonitor'] == true,
            region: capabilities['monitorRegion'] == true,
            adapt: capabilities['displayAdapt'] == true,
            adaptAcrossMonitors:
                capabilities['displayAdaptAcrossMonitors'] == true,
            liveSelection: capabilities['liveMonitorSelection'] == true,
            thumbnails: capabilities['monitorThumbnails'] == true,
            thumbnailBatch: capabilities['monitorThumbnailBatch'] == true,
            sound:
                capabilities['monitorAudio'] == true &&
                (defaultTargetPlatform == TargetPlatform.android ||
                    defaultTargetPlatform == TargetPlatform.iOS),
          );
        }
        _heartbeat = Timer.periodic(
          const Duration(seconds: 3),
          (_) => _send({'type': 'ping'}),
        );
        _syncVolume();
        _changed();
        await _listen(messages, generation);
        return;
      } catch (error) {
        if (generation != _generation) return;
        if (pinMismatch) {
          throw const _ConnectionMessage(
            'Cambió la identidad del PC. Revisa el equipo antes de volver a vincularlo.',
          );
        }
        if (error is _ConnectionMessage) rethrow;
        if (!readyReceived && excluded.isNotEmpty) throw const _Revoked();
        if (error is SocketException ||
            error is HandshakeException ||
            error is WebSocketException ||
            error is HttpException ||
            error is TimeoutException ||
            error is _RouteUnavailable) {
          if (readyReceived) rethrow;
          throw const _RouteUnavailable();
        }
        throw const _ConnectionMessage(
          'El PC envió una respuesta inesperada o no se pudo guardar el vínculo.',
        );
      } finally {
        if (_socket == socket) _socket = null;
        if (_client == client) _client = null;
        unawaited(socket?.close().then<void>((_) {}, onError: (_) {}));
        client.close(force: true);
        unawaited(messages?.cancel());
      }
    }
  }

  Future<LinkRecord> _rememberRoute(
    LinkRecord link,
    PcRoute route,
    WakeInfo? wake,
    String observedName,
    int generation, {
    required bool strict,
  }) => _mutate(() async {
    if (generation != _generation) return link;
    final siblings = saved.where((item) => item.pin == link.pin).toList();
    if (!siblings.contains(link)) {
      throw const _ConnectionMessage('El vínculo cambió. Vuelve a conectar.');
    }
    final updated = link.withVerifiedRoute(route, siblings, observedName, wake);
    if (siblings.length == 1 &&
        jsonEncode(link.toJson()) == jsonEncode(updated.toJson())) {
      return link;
    }
    final previous = [...saved];
    final index = saved.indexOf(link);
    saved[index] = updated;
    saved.removeWhere((item) => item.pin == link.pin && item != updated);
    try {
      await _persist();
      return updated;
    } catch (_) {
      saved
        ..clear()
        ..addAll(previous);
      if (strict) {
        throw const _ConnectionMessage(
          'La dirección se verificó, pero no se pudo guardar.',
        );
      }
      notice = 'No se pudo actualizar el vínculo guardado.';
      return link;
    }
  });

  Future<void> _pair(
    Pc pc,
    PcRoute route,
    Digest fingerprint,
    StreamIterator<dynamic> messages,
    int generation,
  ) async {
    final random = Random.secure();
    final nonce = List<int>.generate(32, (_) => random.nextInt(256));
    _send({
      'v': 1,
      'type': 'pair.request',
      'name': defaultTargetPlatform == TargetPlatform.iOS
          ? 'iOS · PC Controller'
          : 'Android · PC Controller',
      'nonce': _hex(nonce),
      'installationId': ?_installationId,
    });
    final pending = await _receive(messages, const Duration(seconds: 8));
    if (pending['type'] != 'pair.pending') {
      throw _ConnectionMessage(
        (pending['reason'] as String?) ?? 'Solicitud rechazada.',
      );
    }
    final serverNonce = _unhex(pending['nonce'] as String);
    if (serverNonce.length != 32)
      throw const FormatException('Invalid pairing nonce');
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
    if (generation != _generation) return;
    if (decision['type'] != 'pair.accepted') {
      throw const _ConnectionMessage('El PC rechazó la solicitud.');
    }
    final token = decision['token'];
    if (token is! String || token.length != 64)
      throw const FormatException('Invalid pairing token');
    final record = LinkRecord(pc.name, fingerprint.toString(), token, [route]);
    final stored = await _mutate(() async {
      if (generation != _generation) return false;
      saved.add(record);
      try {
        await _persist();
        if (generation == _generation) return true;
        saved.remove(record);
        await _persist();
        return false;
      } catch (_) {
        saved.remove(record);
        throw const _ConnectionMessage('No se pudo guardar el vínculo.');
      }
    });
    if (!stored || generation != _generation) return;
    _send({'type': 'pair.received'});
    await messages.moveNext().timeout(const Duration(seconds: 8));
    if (generation == _generation) {
      scheduleMicrotask(() {
        if (generation == _generation) unawaited(connect(record.pc));
      });
    }
  }

  Future<void> _listen(StreamIterator<dynamic> messages, int generation) async {
    try {
      while (generation == _generation) {
        final message = await _receive(messages, const Duration(seconds: 12));
        if (generation != _generation) return;
        switch (message['type']) {
          case 'preview.ticket'
              when message['id'] is int && message['ticket'] is String:
            screenPreview.acceptDisplays(
              message['id'],
              message['display'],
              message['monitors'],
              blocked: message['otherDisplaysBlocked'] == true,
              pointer: message['cursor'],
            );
            unawaited(screenPreview.open(message['id'], message['ticket']));
          case 'preview.selection'
              when message['id'] is int && message['selection'] is int:
            screenPreview.acceptSelection(
              message['id'],
              message['selection'],
              message['display'],
              message['monitors'],
              blocked: message['otherDisplaysBlocked'] == true,
              pointer: message['cursor'],
            );
          case 'preview.denied'
              when message['id'] is int && message['message'] is String:
            screenPreview.deny(message['id'], message['message']);
          case 'preview.thumbnail':
            screenPreview.acceptThumbnail(
              message['id'],
              message['display'],
              message['jpeg'],
            );
          case 'audio.ticket'
              when message['id'] == screenPreview.requestId &&
                  message['attempt'] is int &&
                  message['ticket'] is String:
            unawaited(
              screenPreview.audio.open(message['attempt'], message['ticket']),
            );
          case 'display.adapt':
            screenPreview.updateDisplayAdaptation(message);
          case 'notice':
            notice = message['message'] as String?;
            _changed();
          case 'clipboard.text':
            final deadline = _clipboardDeadline;
            _clipboardDeadline = null;
            if (deadline == null || DateTime.now().isAfter(deadline)) break;
            final text = message['text'] as String;
            await Clipboard.setData(ClipboardData(text: text));
            if (generation != _generation) return;
            notice = 'Texto del PC copiado en el teléfono.';
            _changed();
          case 'power.state' when powerEnabled != null:
            powerEnabled = message['powerEnabled'] == true;
            if (powerEnabled == false) {
              _powerExpiry?.cancel();
              powerNonce = powerAction = _pendingPowerAction = null;
            }
            _changed();
          case 'power.challenge':
            final action = message['action'];
            if (action == null || action != _pendingPowerAction) break;
            _pendingPowerAction = null;
            powerNonce = message['nonce'] as String;
            powerAction = action as String;
            _expirePowerAfter(const Duration(seconds: 15));
            _changed();
        }
      }
    } on SocketException {
      throw const _RouteUnavailable();
    } on TimeoutException {
      throw const _RouteUnavailable();
    } on WebSocketException {
      throw const _RouteUnavailable();
    }
  }

  static Future<Map<String, dynamic>> _receive(
    StreamIterator<dynamic> messages,
    Duration limit,
  ) async {
    if (limit <= Duration.zero) throw TimeoutException('Connection deadline');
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
      if (pc != null && _link(pc) != null && !_retryBlocked) {
        unawaited(_connect(pc, added: _routeToAdd));
      }
    }
  }

  void _networkChanged() {
    nearby.clear();
    unawaited(
      _native('stopDiscovery').then((_) {
        if (_foreground) discover();
      }),
    );
    final pc = _target;
    if (!_foreground || pc == null || _retryBlocked) {
      _changed();
      return;
    }
    final generation = ++_generation;
    _close();
    if (_link(pc) == null && _routeToAdd == null) {
      notice = 'La red cambió. Vuelve a solicitar el acceso en casa.';
      _changed();
      return;
    }
    final added = _routeToAdd;
    connecting = true;
    _changed();
    _networkReconnect = Timer(const Duration(milliseconds: 400), () {
      if (generation == _generation && _foreground) {
        unawaited(_connect(pc, added: added, retry: added == null));
      }
    });
  }

  bool get supportsVolumeButtons =>
      defaultTargetPlatform == TargetPlatform.android;

  void setVolumeButtons(bool value) {
    if (!supportsVolumeButtons) return;
    volumeButtons = value;
    _syncVolume();
    _changed();
  }

  void _syncVolume() {
    if (supportsVolumeButtons) {
      unawaited(_native('volume', connected && volumeButtons && _foreground));
    }
  }

  void disconnect() {
    ++_generation;
    _target = null;
    _routeToAdd = null;
    notice = null;
    _close();
    _changed();
  }

  void _close() {
    _heartbeat?.cancel();
    _reconnect?.cancel();
    _networkReconnect?.cancel();
    _powerExpiry?.cancel();
    connecting = connected = false;
    _leftHolders.clear();
    screenPreview.reset();
    comparison = null;
    powerNonce = powerAction = _pendingPowerAction = null;
    powerEnabled = null;
    privateRoutes = false;
    activeRoute = null;
    _clipboardDeadline = null;
    _clipboardImages?.close();
    _clipboardImages = null;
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

  void togglePreview() {
    if (!connected || !screenPreview.supported) return;
    if (screenPreview.active) {
      stopPreview();
    } else {
      _startPreview(screenPreview.selectedDisplay);
    }
  }

  void stopPreview() {
    screenPreview.stop();
    _control({'type': 'preview.stop'});
  }

  void selectDisplay(String id) {
    if (!connected ||
        !screenPreview.enhanced ||
        id == screenPreview.selectedDisplay ||
        !screenPreview.displays.any((item) => item.id == id))
      return;
    if (screenPreview.canSwitchInStream) {
      _switchPreviewDisplay(id);
      return;
    }
    screenPreview.stop(
      switching: screenPreview.sessionAdaptation && screenPreview.active,
    );
    _startPreview(id);
  }

  void requestMonitorThumbnail([String? display]) {
    if (!connected ||
        !screenPreview.active ||
        screenPreview.image == null ||
        !screenPreview.thumbnailsSupported)
      return;
    _control({
      'type': 'preview.thumbnail',
      'id': screenPreview.requestId,
      if (display != null) 'display': display,
    });
  }

  void toggleMonitorAudio() {
    final audio = screenPreview.audio;
    if (audio.active) {
      audio.stop();
      return;
    }
    if (!connected ||
        !screenPreview.active ||
        screenPreview.image == null ||
        !audio.supported)
      return;
    _control({
      'type': 'audio.start',
      'id': screenPreview.requestId,
      'attempt': audio.begin(),
    });
  }

  void refreshDisplays() {
    if (!connected || !screenPreview.enhanced) return;
    final display = screenPreview.selectedDisplay;
    if (display != null && screenPreview.canSwitchInStream) {
      _switchPreviewDisplay(display);
      return;
    }
    screenPreview.stop(
      switching: screenPreview.sessionAdaptation && screenPreview.active,
    );
    _startPreview(display);
  }

  void _switchPreviewDisplay(String id) {
    _control({
      'type': 'preview.select',
      'id': screenPreview.requestId,
      'selection': screenPreview.switchDisplay(id),
      'display': id,
    });
  }

  void _startPreview(String? display) {
    final viewport = screenPreview.viewport;
    _control({
      'type': 'preview.start',
      'id': screenPreview.begin(),
      if (screenPreview.directControl) 'mode': 'monitor',
      if (screenPreview.enhanced) 'enhanced': true,
      if (screenPreview.regional) 'regional': true,
      if (screenPreview.adaptable) 'adaptable': true,
      if (screenPreview.liveSelection) 'liveSelection': true,
      'monitorSession': ?screenPreview.monitorSession,
      if (screenPreview.enhanced && display != null) 'display': display,
      if (screenPreview.enhanced && viewport != null) ...{
        'width': viewport.$1,
        'height': viewport.$2,
      },
    });
  }

  void updatePreviewViewport(int width, int height) {
    final viewport = (width, height);
    if (screenPreview.viewport == viewport) return;
    screenPreview.viewport = viewport;
    if (screenPreview.enhanced && screenPreview.active) {
      _control({
        'type': 'preview.viewport',
        'id': screenPreview.requestId,
        'width': width,
        'height': height,
      });
    }
  }

  void monitorPointer(String phase, int x, int y, {int? delta}) {
    if (!screenPreview.directControl ||
        !screenPreview.active ||
        screenPreview.enhanced && screenPreview.image == null)
      return;
    _control({
      'type': 'monitor.pointer',
      if (screenPreview.enhanced) 'id': screenPreview.requestId,
      if (screenPreview.regional) 'revision': screenPreview.frameRevision,
      if (screenPreview.liveSelection) 'selection': screenPreview.selection,
      if (screenPreview.frameDisplaySize case final dimensions?) ...{
        'screenWidth': dimensions.width.toInt(),
        'screenHeight': dimensions.height.toInt(),
      },
      'phase': phase,
      'x': x,
      'y': y,
      'delta': ?delta,
    });
  }

  void adaptDisplay(String action) {
    if (!screenPreview.active || !screenPreview.adaptable) return;
    final operation = screenPreview.displayAdaptation?['operation'];
    _control({
      'type': 'display.adapt',
      'id': screenPreview.requestId,
      'action': action,
      if (operation is String && action != 'offer') 'operation': operation,
    });
  }

  void updateMonitorRegion(Rect region, int revision) {
    if (!screenPreview.regional || !screenPreview.active) return;
    int edge(double fraction) => (fraction * 65535).round();
    _control({
      'type': 'preview.region',
      'id': screenPreview.requestId,
      'revision': revision,
      if (screenPreview.liveSelection) 'selection': screenPreview.selection,
      'left': edge(region.left),
      'top': edge(region.top),
      'right': edge(region.right),
      'bottom': edge(region.bottom),
    });
  }

  String _zoomKey(String display) =>
      'pc-monitor-zoom-${_target?.identity ?? _target?.endpoint}-$display';

  Future<double?> restoreMonitorZoom(String display) async {
    try {
      return double.tryParse(await _storage.read(key: _zoomKey(display)) ?? '');
    } on Exception {
      return null;
    }
  }

  Future<void> rememberMonitorZoom(String display, double value) async {
    try {
      await _storage.write(key: _zoomKey(display), value: value.toString());
    } on Exception {
      // Zoom is available even if the device cannot save preferences.
    }
  }

  void move(int dx, int dy) =>
      _control({'type': 'pointer.move', 'dx': dx, 'dy': dy});
  void scroll(int delta) =>
      _control({'type': 'pointer.scroll', 'delta': delta});
  void button(String button, [String phase = 'click']) =>
      _control({'type': 'pointer.button', 'button': button, 'phase': phase});
  void holdLeft(Object owner, bool held) {
    if (!connected) return;
    if (held) {
      if (_leftHolders.add(owner) && _leftHolders.length == 1)
        button('left', 'down');
    } else if (_leftHolders.remove(owner) && _leftHolders.isEmpty) {
      button('left', 'up');
    }
  }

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

  Future<void> exchangeClipboardImage({required bool send}) async {
    final images = _clipboardImages;
    if (!connected || images == null || images.busy) return;
    final transfer = images.transfer(send: send);
    notice = send ? 'Enviando imagen al PC…' : 'Copiando imagen del PC…';
    _changed();
    String message;
    try {
      await transfer;
      message = send
          ? 'Imagen copiada al portapapeles del PC.'
          : 'Imagen copiada al portapapeles del teléfono.';
    } on Exception catch (error) {
      final code = switch (error) {
        ClipboardImageError() => error.code,
        PlatformException() => error.code,
        _ => null,
      };
      message = switch (code) {
        'empty' =>
          send
              ? 'Copia una imagen en el teléfono e intenta de nuevo.'
              : 'Copia una imagen en el PC e intenta de nuevo.',
        'size' => 'La imagen supera el límite de 16 MB o 12 megapíxeles.',
        'invalid' => 'No se pudo leer esta imagen. Prueba con otra.',
        'locked' => 'Desbloquea Windows para copiar imágenes.',
        'busy' => 'Hay una imagen en transferencia. Intenta de nuevo.',
        _ => 'No se pudo copiar la imagen. Comprueba la conexión e intenta de nuevo.',
      };
    }
    if (!identical(images, _clipboardImages)) return;
    notice = message;
    _changed();
  }

  void preparePower(String action) {
    if (!connected ||
        powerEnabled == false ||
        _pendingPowerAction != null ||
        powerNonce != null)
      return;
    notice = null;
    _pendingPowerAction = action;
    _expirePowerAfter(const Duration(seconds: 5));
    _control({'type': 'power.prepare', 'action': action});
    _changed();
  }

  void finishPower({required bool confirmed}) {
    final nonce = powerNonce;
    final wasPending = _pendingPowerAction != null;
    if (nonce == null && !wasPending) return;
    _powerExpiry?.cancel();
    powerNonce = powerAction = _pendingPowerAction = null;
    if (confirmed && nonce != null) {
      _control({'type': 'power.confirm', 'nonce': nonce});
    } else if (powerEnabled != null) {
      _control({'type': 'power.cancel'});
    }
    _changed();
  }

  void _expirePowerAfter(Duration duration) {
    _powerExpiry?.cancel();
    _powerExpiry = Timer(duration, () {
      powerNonce = powerAction = _pendingPowerAction = null;
      _changed();
    });
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _close();
    screenPreview.dispose();
    unawaited(_eventSubscription.cancel());
    super.dispose();
  }
}

class _ConnectionMessage implements Exception {
  const _ConnectionMessage(this.text, {this.retryOnNetwork = false});
  final String text;
  final bool retryOnNetwork;
}

class _Revoked extends _ConnectionMessage {
  const _Revoked()
    : super(
        'El PC retiró el acceso. Olvida el equipo y vuelve a vincularlo en casa.',
      );
}

class _RouteUnavailable implements Exception {
  const _RouteUnavailable();
}
