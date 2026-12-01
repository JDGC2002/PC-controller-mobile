import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/painting.dart';

class ScreenPreview extends ChangeNotifier {
  static const _maxFrameBytes = 128 * 1024;
  Uri? _uri;
  String? _pin;
  int _request = 0;
  bool _active = false;
  bool get active => _active;
  Timer? _ticketDeadline;
  HttpClient? _client;
  WebSocket? _socket;
  ImageProvider? _image;
  ImageProvider? get image => _image;
  String? message;
  bool get supported => _uri != null;

  void configure(Uri controlUri, String pin) {
    _uri = controlUri.replace(path: '/preview');
    _pin = pin;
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
        _clearImage();
        _image = ResizeImage(
          MemoryImage(data is Uint8List ? data : Uint8List.fromList(data)),
          width: 640,
          height: 640,
          policy: ResizeImagePolicy.fit,
        );
        notifyListeners();
      }
    } on Exception {
      // The control socket has its own lifecycle.
    } finally {
      client.close(force: true);
      if (request == _request) {
        stop(reason: 'Vista pausada. Comprueba que Windows esté desbloqueado.');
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
    _clearImage();
    _active = false;
    message = reason;
    notifyListeners();
  }

  void _clearImage() {
    final previous = _image;
    if (previous != null) unawaited(previous.evict());
    _image = null;
  }

  void reset() {
    _uri = null;
    _pin = null;
    stop();
  }
}
