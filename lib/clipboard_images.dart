import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder, Uint8List;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show MethodChannel;

const maxClipboardImage = 16 * 1024 * 1024;
const _chunkSize = 64 * 1024;

class ClipboardImageError implements Exception {
  const ClipboardImageError(this.code);
  final String code;
}

class ClipboardImages {
  ClipboardImages(Uri control, this._pin, this._key)
    : _uri = control.replace(path: '/clipboard-image');

  static const _platform = MethodChannel('pc_controller/clipboard_images');
  final Uri _uri;
  final String _pin;
  final String _key;
  HttpClient? _client;
  bool _closed = false;
  bool busy = false;

  Future<void> transfer({required bool send}) async {
    if (_closed || busy) return;
    busy = true;
    WebSocket? socket;
    StreamIterator<dynamic>? messages;
    try {
      final outgoing = send
          ? await _platform.invokeMethod<Uint8List>('read')
          : null;
      if (_closed) return;
      if (send && outgoing == null) throw const ClipboardImageError('empty');
      if (outgoing != null) _checkSize(outgoing.length);

      var pinned = false;
      final client = HttpClient(
        context: SecurityContext(withTrustedRoots: false),
      );
      _client = client;
      client.findProxy = (_) => 'DIRECT';
      client.connectionTimeout = const Duration(seconds: 5);
      client.badCertificateCallback = (certificate, _, _) {
        pinned = !_closed && sha256.convert(certificate.der).toString() == _pin;
        return pinned;
      };
      socket = await WebSocket.connect(
        _uri.toString(),
        customClient: client,
        compression: CompressionOptions.compressionOff,
      ).timeout(const Duration(seconds: 5));
      if (_closed) return;
      if (!pinned) throw const ClipboardImageError('unavailable');
      final incoming = StreamIterator<dynamic>(socket);
      messages = incoming;
      socket.add(
        jsonEncode({
          'key': _key,
          'action': send ? 'write' : 'read',
          if (outgoing != null) 'size': outgoing.length,
        }),
      );

      if (outgoing != null) {
        await _status(incoming, 'ready');
        await socket
            .addStream(_chunks(outgoing))
            .timeout(const Duration(seconds: 29));
        await _status(incoming, 'ok');
      } else {
        final info = await _status(incoming, 'ok');
        final size = info['size'];
        if (size is! int) throw const ClipboardImageError('invalid');
        final bytes = await readClipboardImage(
          size,
          () async => await _moveNext(incoming) ? incoming.current : null,
        );
        if (!_closed) await _platform.invokeMethod<void>('write', bytes);
      }
    } finally {
      _client?.close(force: true);
      _client = null;
      unawaited(socket?.close().then<void>((_) {}, onError: (_) {}));
      unawaited(messages?.cancel());
      busy = false;
    }
  }

  void close() {
    _closed = true;
    _client?.close(force: true);
  }

  static Stream<Uint8List> _chunks(Uint8List data) async* {
    for (var offset = 0; offset < data.length; offset += _chunkSize) {
      yield Uint8List.sublistView(
        data,
        offset,
        min(data.length, offset + _chunkSize),
      );
    }
  }

  static Future<bool> _moveNext(StreamIterator<dynamic> messages) =>
      messages.moveNext().timeout(const Duration(seconds: 8));

  static Future<Map<String, dynamic>> _status(
    StreamIterator<dynamic> messages,
    String expected,
  ) async {
    if (!await _moveNext(messages) || messages.current is! String) {
      throw const ClipboardImageError('unavailable');
    }
    final decoded = jsonDecode(messages.current as String);
    if (decoded is! Map<String, dynamic>) {
      throw const ClipboardImageError('invalid');
    }
    final status = decoded['status'];
    if (status != expected) {
      throw ClipboardImageError(status is String ? status : 'invalid');
    }
    return decoded;
  }
}

void _checkSize(int size) {
  if (size < 33 || size > maxClipboardImage) {
    throw const ClipboardImageError('size');
  }
}

Future<Uint8List> readClipboardImage(
  int size,
  Future<Object?> Function() next,
) async {
  _checkSize(size);
  final bytes = BytesBuilder(copy: false);
  while (bytes.length < size) {
    final chunk = await next();
    if (chunk is! List<int> ||
        chunk.isEmpty ||
        chunk.length > _chunkSize ||
        chunk.length > size - bytes.length) {
      throw const ClipboardImageError('invalid');
    }
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}
