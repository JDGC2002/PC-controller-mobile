import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;

import 'monitor_audio.dart';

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
  ui.Image? _overview;
  ui.Image? get overview => _overview;
  String? message;
  bool get supported => _uri != null;
  bool directControl = false;
  bool enhanced = false;
  bool regional = false;
  bool adaptable = false;
  bool sessionAdaptation = false;
  bool liveSelection = false;
  int _selection = 0;
  int get selection => _selection;
  bool _selectionAccepted = true;
  bool get canSwitchInStream =>
      liveSelection && _active && (_image != null || _selection > 0);
  String? monitorSession;
  bool thumbnailsSupported = false;
  bool batchThumbnails = false;
  final audio = MonitorAudio();
  final _thumbnails = <String, Uint8List>{};
  Uint8List? thumbnail(String id) => _thumbnails[id];
  ui.Size? frameDisplaySize;
  Map<String, dynamic>? displayAdaptation;
  int trialSeconds = 0;
  ui.Size? _originalDisplaySize;
  bool _sawTemporaryMode = false;
  Timer? _trialTimer;
  int frameRevision = 0;
  ui.Rect frameRegion = const ui.Rect.fromLTWH(0, 0, 1, 1);
  ui.Offset? cursor;
  List<PreviewDisplay> displays = const [];
  String? selectedDisplay;
  bool otherDisplaysBlocked = false;
  (int, int)? viewport;

  void configure(
    Uri controlUri,
    String pin, {
    bool monitor = false,
    bool adaptive = false,
    bool region = false,
    bool adapt = false,
    bool adaptAcrossMonitors = false,
    bool liveSelection = false,
    bool thumbnails = false,
    bool thumbnailBatch = false,
    bool sound = false,
  }) {
    _uri = controlUri.replace(path: '/preview');
    _pin = pin;
    directControl = monitor;
    enhanced = monitor && adaptive;
    regional = enhanced && region;
    adaptable = regional && adapt;
    sessionAdaptation = adaptable && adaptAcrossMonitors;
    this.liveSelection = sessionAdaptation && liveSelection;
    thumbnailsSupported = enhanced && thumbnails;
    batchThumbnails = thumbnailsSupported && thumbnailBatch;
    audio.configure(directControl && sound ? controlUri : null, pin);
  }

  int switchDisplay(String id) {
    final selection = ++_selection;
    _selectionAccepted = false;
    selectedDisplay = id;
    _clearFrame();
    notifyListeners();
    return selection;
  }

  void acceptSelection(
    int request,
    int selection,
    Object? selected,
    Object? items, {
    required bool blocked,
    Object? pointer,
  }) {
    if (request != _request ||
        !_active ||
        !liveSelection ||
        selection != _selection) {
      return;
    }
    _selectionAccepted = true;
    acceptDisplays(
      request,
      selected,
      items,
      blocked: blocked,
      pointer: pointer,
    );
  }

  void acceptDisplays(
    int request,
    Object? selected,
    Object? items, {
    required bool blocked,
    Object? pointer,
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
    _thumbnails.removeWhere(
      (id, _) => !displays.any((display) => display.id == id),
    );
    cursor = switch (pointer) {
      {'x': final num x, 'y': final num y}
          when x >= 0 && x <= 1 && y >= 0 && y <= 1 =>
        ui.Offset(x.toDouble(), y.toDouble()),
      _ => null,
    };
    notifyListeners();
  }

  void acceptThumbnail(Object? request, Object? display, Object? jpeg) {
    if (request != _request ||
        !_active ||
        !thumbnailsSupported ||
        display is! String ||
        !displays.any((item) => item.id == display) ||
        jpeg is! String ||
        jpeg.length > 16384)
      return;
    try {
      final bytes = base64Decode(jpeg);
      if (bytes.length < 4 ||
          bytes.length > 12288 ||
          bytes[0] != 255 ||
          bytes[1] != 216)
        return;
      _thumbnails[display] = bytes;
      notifyListeners();
    } on FormatException {
      // A malformed thumbnail does not affect the live preview.
    }
  }

  int begin() {
    if (sessionAdaptation && monitorSession == null) {
      final random = Random.secure();
      monitorSession = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
    }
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
        final header = liveSelection
            ? 32
            : adaptable
            ? 28
            : regional
            ? 20
            : 0;
        if (data is! List<int> ||
            data.length > _maxFrameBytes + header ||
            data.length < 4 + header ||
            data[header] != 255 ||
            data[header + 1] != 216) {
          break;
        }
        final bytes = data is Uint8List ? data : Uint8List.fromList(data);
        final selection = liveSelection
            ? ByteData.sublistView(bytes).getInt32(28)
            : 0;
        bool currentSelection() =>
            selection == _selection && _selectionAccepted;
        if (!currentSelection()) {
          socket.add(const [0]);
          continue;
        }
        final frame = await _decode(Uint8List.sublistView(bytes, header));
        if (request != _request) {
          frame.dispose();
          return;
        }
        if (!currentSelection()) {
          frame.dispose();
          socket.add(const [0]);
          continue;
        }
        _image?.dispose();
        _image = frame;
        if (regional) {
          final fields = ByteData.sublistView(bytes, 0, header);
          frameRevision = fields.getInt32(0);
          frameRegion = ui.Rect.fromLTRB(
            fields.getInt32(4) / 65535,
            fields.getInt32(8) / 65535,
            fields.getInt32(12) / 65535,
            fields.getInt32(16) / 65535,
          );
          if (adaptable) {
            final width = fields.getInt32(20);
            final height = fields.getInt32(24);
            if (width <= 0 || height <= 0) break;
            final size = ui.Size(width.toDouble(), height.toDouble());
            if (_originalDisplaySize case final original?) {
              if (size != original) {
                _sawTemporaryMode = true;
              } else if (_sawTemporaryMode) {
                _trialTimer?.cancel();
                trialSeconds = 0;
                displayAdaptation = null;
                _originalDisplaySize = null;
                _sawTemporaryMode = false;
              }
            }
            if (frameDisplaySize != size) {
              _overview?.dispose();
              _overview = null;
            }
            frameDisplaySize = size;
          }
          if (frameRegion == const ui.Rect.fromLTWH(0, 0, 1, 1)) {
            _overview?.dispose();
            _overview = frame.clone();
          }
        }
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

  void stop({String? reason, bool switching = false}) {
    audio.stop();
    ++_request;
    _ticketDeadline?.cancel();
    final socket = _socket;
    _socket = null;
    unawaited(socket?.close().then<void>((_) {}, onError: (_) {}));
    _client?.close(force: true);
    _client = null;
    if (!switching) {
      _thumbnails.clear();
      monitorSession = null;
    }
    _clearFrame();
    _selection = 0;
    _selectionAccepted = true;
    _trialTimer?.cancel();
    if (!switching || displayAdaptation?['status'] != 'kept') {
      displayAdaptation = null;
    }
    trialSeconds = 0;
    _active = false;
    message = reason;
    notifyListeners();
  }

  void _clearFrame() {
    _image?.dispose();
    _image = null;
    _overview?.dispose();
    _overview = null;
    frameRevision = 0;
    frameRegion = const ui.Rect.fromLTWH(0, 0, 1, 1);
    cursor = null;
    frameDisplaySize = null;
    _originalDisplaySize = null;
    _sawTemporaryMode = false;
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

  void updateDisplayAdaptation(Map<String, dynamic> event) {
    if (event['id'] != _request || !_active || !adaptable) return;
    _trialTimer?.cancel();
    if (event['status'] == 'normal') {
      displayAdaptation = null;
      trialSeconds = 0;
      notifyListeners();
      return;
    }
    final previousOperation = displayAdaptation?['operation'];
    if (event['status'] == 'applying') {
      _originalDisplaySize = frameDisplaySize;
      _sawTemporaryMode = false;
    }
    displayAdaptation = {
      ...event,
      if (!event.containsKey('operation') && previousOperation is String)
        'operation': previousOperation,
    };
    trialSeconds = event['seconds'] is int ? event['seconds'] : 0;
    if (trialSeconds > 0) {
      _trialTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (--trialSeconds <= 0) {
          timer.cancel();
          displayAdaptation = {
            'status': 'expired',
            'message': 'Windows está restaurando la pantalla.',
          };
        }
        notifyListeners();
      });
    }
    notifyListeners();
  }

  void reset() {
    _uri = null;
    _pin = null;
    directControl = false;
    enhanced = false;
    regional = false;
    adaptable = false;
    sessionAdaptation = false;
    liveSelection = false;
    thumbnailsSupported = false;
    batchThumbnails = false;
    audio.configure(null, null);
    displays = const [];
    selectedDisplay = null;
    otherDisplaysBlocked = false;
    stop();
  }

  @override
  void dispose() {
    audio.stop();
    audio.dispose();
    super.dispose();
  }
}
