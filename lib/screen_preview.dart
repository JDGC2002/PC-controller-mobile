import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;

class PreviewDisplay {
  const PreviewDisplay(
    this.id,
    this.index,
    this.primary,
    this.width,
    this.height,
  );
  final String id;
  final int index;
  final bool primary;
  final int width;
  final int height;

  String get label => 'Monitor $index${primary ? ' · Principal' : ''}';
}

class ScreenPreview extends ChangeNotifier {
  static const _maxFrameBytes = 384 * 1024;
  Uri? _uri;
  String? _pin;
  int _request = 0;
  int get requestId => _request;
  bool _active = false;
  bool get active => _active;
  Timer? _ticketDeadline;
  HttpClient? _client;
  WebSocket? _socket;
  ui.Image? _image;
  ui.Image? get image => _image;
  String? message;
  bool get supported => _uri != null;
  bool directControl = false;
  bool enhanced = false;
  List<PreviewDisplay> displays = const [];
  String? selectedDisplay;
  bool otherDisplaysBlocked = false;
  (int, int)? viewport;

  void configure(
    Uri controlUri,
    String pin, {
    bool monitor = false,
    bool adaptive = false,
  }) {
    _uri = controlUri.replace(path: '/preview');
    _pin = pin;
    directControl = monitor;
    enhanced = monitor && adaptive;
  }

  void acceptDisplays(
    int request,
    Object? selected,
    Object? items, {
    required bool blocked,
  }) {
    if (request != _request || !_active || !enhanced || items is! List) return;
    displays = [
      for (final item in items.take(32))
        if (item
            case {
              'id': final String id,
              'index': final int index,
              'primary': final bool primary,
              'width': final int width,
              'height': final int height,
            }
            when id.isNotEmpty && width > 0 && height > 0)
          PreviewDisplay(id, index, primary, width, height),
    ];
    selectedDisplay =
        selected is String && displays.any((item) => item.id == selected)
        ? selected
        : null;
    otherDisplaysBlocked = blocked;
    notifyListeners();
  }

  int begin() {
    _active = true;
    message = null;
    final request = ++_request;
    _ticketDeadline = Timer(const Duration(seconds: 5), () {
      deny(request, 'Windows no respondió a la solicitud de pantalla.');
    });
    notifyListeners();
    return request;
  }

  void deny(int request, String reason) {
    if (request != _request || !_active) return;
    stop(reason: reason);
  }

  Future<void> open(int request, String ticket) async {
    final uri = _uri;
    final pin = _pin;
    if (request != _request ||
        !_active ||
        uri == null ||
        pin == null ||
        _client != null ||
        !RegExp(r'^[A-F0-9]{64}$').hasMatch(ticket)) {
      return;
    }
    _ticketDeadline?.cancel();
    var pinned = false;
    final client = HttpClient(
      context: SecurityContext(withTrustedRoots: false),
    );
    client.findProxy = (_) => 'DIRECT';
    client.connectionTimeout = const Duration(seconds: 5);
    client.badCertificateCallback = (certificate, _, _) {
      pinned =
          request == _request &&
          sha256.convert(certificate.der).toString() == pin;
      return pinned;
    };
    _client = client;
    WebSocket? socket;
    try {
      socket = await WebSocket.connect(uri.toString(), customClient: client)
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () {
              client.close(force: true);
              throw TimeoutException('Preview connection');
            },
          );
      if (request != _request || !pinned) return;
      _socket = socket;
      socket.add(jsonEncode({'ticket': ticket}));
      await for (final data in socket.timeout(const Duration(seconds: 4))) {
        if (request != _request) return;
        if (data is! List<int> ||
            data.length > _maxFrameBytes ||
            data.length < 4 ||
            data[0] != 255 ||
            data[1] != 216) {
          break;
        }
        final frame = await _decode(
          data is Uint8List ? data : Uint8List.fromList(data),
        );
        if (request != _request) {
          frame.dispose();
          return;
        }
        _image?.dispose();
        _image = frame;
        notifyListeners();
        if (directControl && request == _request) socket.add(const [0]);
      }
    } on Exception {
      // The control socket has its own lifecycle.
    } finally {
      client.close(force: true);
      if (request == _request) {
        stop(
          reason: enhanced
              ? 'Vista pausada. Comprueba Windows o actualiza la lista de monitores.'
              : 'Vista pausada. Comprueba que Windows esté desbloqueado.',
        );
      }
      unawaited(socket?.close().then<void>((_) {}, onError: (_) {}));
    }
  }

  void stop({String? reason}) {
    ++_request;
    _ticketDeadline?.cancel();
    final socket = _socket;
    _socket = null;
    unawaited(socket?.close().then<void>((_) {}, onError: (_) {}));
    _client?.close(force: true);
    _client = null;
    _image?.dispose();
    _image = null;
    _active = false;
    message = reason;
    notifyListeners();
  }

  static Future<ui.Image> _decode(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width > 1600 || descriptor.height > 1600) {
          throw const FormatException('Tamaño de pantalla no válido');
        }
        final codec = await descriptor.instantiateCodec();
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  void reset() {
    _uri = null;
    _pin = null;
    directControl = false;
    enhanced = false;
    displays = const [];
    selectedDisplay = null;
    otherDisplaysBlocked = false;
    stop();
  }
}
