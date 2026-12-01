import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AndroidUpdate {
  const AndroidUpdate(
    this.version,
    this.versionCode,
    this.notes,
    this.size,
    this.hash,
  );

  final String version;
  final int versionCode;
  final String notes;
  final int size;
  final String hash;

  static AndroidUpdate parse(Object? value) {
    if (value is! Map<String, dynamic> ||
        value['version'] is! String ||
        !RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+$').hasMatch(value['version']) ||
        value['versionCode'] is! int ||
        value['versionCode'] < 1 ||
        value['notes'] is! String ||
        value['size'] is! int ||
        value['size'] < 1 ||
        value['size'] > 512 * 1024 * 1024 ||
        value['sha256'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(value['sha256'])) {
      throw const FormatException('Versión de Android inválida');
    }
    return AndroidUpdate(
      value['version'],
      value['versionCode'],
      value['notes'],
      value['size'],
      value['sha256'],
    );
  }
}

class AndroidUpdates {
  static const _host = 'pc-controller.jhondgomez.com';
  static const _platform = MethodChannel('pc_controller/updates');
  static const _storage = FlutterSecureStorage();
  static const _cacheKey = 'android_update_check';
  static const _idleTimeout = Duration(seconds: 12);

  Future<AndroidUpdate?> check({bool manual = false}) async {
    final localCode = await _platform.invokeMethod<int>('versionCode');
    if (localCode == null) throw StateError('Versión instalada desconocida');
    final now = DateTime.now().toUtc();
    if (!manual) {
      try {
        final cached = await _storage.read(key: _cacheKey);
        if (cached != null) {
          final data = jsonDecode(cached) as Map<String, dynamic>;
          final checked = DateTime.parse(data['checked'] as String);
          if (!now.isBefore(checked) &&
              now.difference(checked) < const Duration(days: 1)) {
            final release = AndroidUpdate.parse(data['release']);
            return release.versionCode > localCode ? release : null;
          }
        }
      } on Exception {
        // An unreadable cache can be rebuilt from the next successful check.
      } on TypeError {
        // The saved entry may be from a different schema.
      }
    }

    final client = HttpClient()..connectionTimeout = _idleTimeout;
    try {
      final response = await _get(client, '/updates.json');
      final bytes = <int>[];
      await for (final chunk in response.timeout(_idleTimeout)) {
        if (bytes.length + chunk.length > 16384)
          throw const FormatException('Catálogo demasiado grande');
        bytes.addAll(chunk);
      }
      final catalog = jsonDecode(utf8.decode(bytes));
      if (catalog is! Map<String, dynamic> || catalog['schema'] != 1) {
        throw const FormatException('Catálogo inválido');
      }
      final release = AndroidUpdate.parse(catalog['android']);
      try {
        await _storage.write(
          key: _cacheKey,
          value: jsonEncode({
            'checked': now.toIso8601String(),
            'release': catalog['android'],
          }),
        );
      } on Exception {
        // The check also works when the cache is temporarily unavailable.
      }
      return release.versionCode > localCode ? release : null;
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> downloadAndInstall(AndroidUpdate update) async {
    final path = await _platform.invokeMethod<String>('prepare');
    if (path == null) return false;
    final target = File(path);
    final partial = File('$path.part');
    final client = HttpClient()
      ..connectionTimeout = _idleTimeout
      ..autoUncompress = false;
    try {
      final response = await _get(
        client,
        '/descargas/android/${update.version}',
      );
      if (response.contentLength != update.size)
        throw const FormatException('Tamaño de descarga inesperado');
      var received = 0;
      final sink = partial.openWrite();
      try {
        await sink.addStream(
          response.timeout(_idleTimeout).map((chunk) {
            received += chunk.length;
            if (received > update.size)
              throw const FormatException('Descarga demasiado grande');
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }
      final digest = await sha256.bind(partial.openRead()).first;
      if (received != update.size || digest.toString() != update.hash) {
        throw const FormatException(
          'El APK descargado no coincide con la versión publicada',
        );
      }
      await partial.rename(target.path);
      await _platform.invokeMethod<void>('install');
      return true;
    } finally {
      client.close(force: true);
      if (await partial.exists()) await partial.delete();
    }
  }

  Future<HttpClientResponse> _get(HttpClient client, String path) async {
    final request = await client
        .getUrl(Uri.https(_host, path))
        .timeout(_idleTimeout);
    request.followRedirects = false;
    final response = await request.close().timeout(_idleTimeout);
    if (response.statusCode != HttpStatus.ok)
      throw HttpException('HTTP ${response.statusCode}');
    return response;
  }
}
