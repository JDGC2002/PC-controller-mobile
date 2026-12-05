import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/services.dart' show MethodChannel;

class MonitorAudio extends ChangeNotifier {
  static const _platform = MethodChannel('pc_controller/monitor_audio');
  Uri? _uri;
  String? _pin;
  HttpClient? _client;
  WebSocket? _socket;
  Timer? _deadline;
  bool _active = false;
  bool get active => _active;
  bool get supported => _uri != null;
  String? error;
  int _attempt = 0;

  void configure(Uri? control, String? pin) {
    _uri = control?.replace(path: '/monitor-audio');
    _pin = pin;
  }

  int begin() {
    error = null;
    _active = true;
    _deadline = Timer(
      const Duration(seconds: 5),
      () => stop(reason: 'Windows no inició el audio.'),
    );
    notifyListeners();
    return ++_attempt;
  }

  Future<void> open(int attempt, String ticket) async {
    final uri = _uri;
    final pin = _pin;
    if (!_active ||
        attempt != _attempt ||
        _client != null ||
        uri == null ||
        !RegExp(r'^[A-F0-9]{64}$').hasMatch(ticket))
      return;
    _deadline?.cancel();
    final client = HttpClient(
      context: SecurityContext(withTrustedRoots: false),
    );
    client.findProxy = (_) => 'DIRECT';
    client.connectionTimeout = const Duration(seconds: 4);
    var pinned = false;
    client.badCertificateCallback = (certificate, _, _) {
      pinned =
          attempt == _attempt &&
          sha256.convert(certificate.der).toString() == pin;
      return pinned;
    };
    _client = client;
    WebSocket? socket;
    StreamIterator<dynamic>? pending;
    try {
      socket = await WebSocket.connect(
        uri.toString(),
        customClient: client,
        compression: CompressionOptions.compressionOff,
      ).timeout(const Duration(seconds: 4));
      if (attempt != _attempt || !pinned) return;
      _socket = socket;
      socket.add(jsonEncode({'ticket': ticket}));
      final frames = StreamIterator<dynamic>(socket);
      pending = frames;
      if (!await frames.moveNext().timeout(const Duration(seconds: 4)) ||
          frames.current is! String ||
          attempt != _attempt)
        return;
      final header = jsonDecode(frames.current as String);
      if (header is! Map || header['rate'] is! int) return;
      final rate = header['rate'] as int;
      if (rate < 8000 || rate > 192000) return;
      await _platform.invokeMethod<void>('start', rate);
      while (attempt == _attempt && await frames.moveNext()) {
        if (attempt != _attempt) return;
        final frame = frames.current;
        if (frame is! List<int> ||
            frame.isEmpty ||
            frame.length > 256000 ||
            frame.length % 4 != 0)
          break;
        await _platform.invokeMethod<void>(
          'write',
          frame is Uint8List ? frame : Uint8List.fromList(frame),
        );
      }
    } on Exception {
      // Failure is local to audio.
    } finally {
      if (attempt == _attempt) stop(reason: 'Se interrumpió el audio del PC.');
      client.close(force: true);
      unawaited(pending?.cancel());
      unawaited(socket?.close().then<void>((_) {}, onError: (_) {}));
    }
  }

  void stop({String? reason}) {
    if (!_active) return;
    _active = false;
    error = reason;
    ++_attempt;
    _deadline?.cancel();
    _client?.close(force: true);
    _client = null;
    final socket = _socket;
    _socket = null;
    unawaited(socket?.close().then<void>((_) {}, onError: (_) {}));
    unawaited(
      _platform.invokeMethod<void>('stop').then<void>((_) {}, onError: (_) {}),
    );
    notifyListeners();
  }
}
