import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'controller.dart';

class MonitorView extends StatefulWidget {
  const MonitorView({
    super.key,
    required this.controller,
    required this.keyboard,
    required this.onPointerDown,
  });

  final Controller controller;
  final Widget Function(VoidCallback close) keyboard;
  final VoidCallback onPointerDown;

  @override
  State<MonitorView> createState() => _MonitorViewState();
}

class _MonitorViewState extends State<MonitorView> {
  static const _platform = MethodChannel('pc_controller/platform');
  late final Listenable _state;
  bool _typing = false;

  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    _state = Listenable.merge([controller, controller.screenPreview]);
    unawaited(_setFullscreen(true));
    controller.togglePreview();
  }

  Future<void> _setFullscreen(bool enabled) async {
    try {
      await SystemChrome.setPreferredOrientations(
        enabled
            ? [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ]
            : [],
      );
      if (enabled && !mounted) return;
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: enabled ? const [] : SystemUiOverlay.values,
        );
      } else {
        await _platform.invokeMethod<void>('monitorFullscreen', enabled);
      }
    } on PlatformException {
      // The view also adapts to the orientation the system provides.
    } on MissingPluginException {
      // Widget tests have no native activity.
    }
  }

  @override
  void dispose() {
    if (widget.controller.screenPreview.active) {
      widget.controller.togglePreview();
    }
    unawaited(_setFullscreen(false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final preview = controller.screenPreview;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, viewport) {
            final landscape =
                MediaQuery.orientationOf(context) == Orientation.landscape;
            final controls = Flex(
              direction: landscape ? Axis.vertical : Axis.horizontal,
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Salir del modo monitor',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => Navigator.pop(context),
                ),
                IconButton(
                  tooltip: 'Teclado del monitor',
                  icon: const Icon(Icons.keyboard_outlined),
                  onPressed: () => setState(() => _typing = !_typing),
                ),
              ],
            );
            final display = ListenableBuilder(
              listenable: _state,
              builder: (context, _) {
                final frame = preview.image;
                if (frame == null) {
                  return Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            preview.active
                                ? 'Conectando con el monitor…'
                                : preview.message ??
                                      (controller.connected
                                          ? 'Vista pausada'
                                          : 'Se perdió la conexión con el PC.'),
                            textAlign: TextAlign.center,
                          ),
                          if (!preview.active &&
                              controller.connected &&
                              preview.supported)
                            TextButton(
                              onPressed: controller.togglePreview,
                              child: const Text('Reintentar'),
                            ),
                        ],
                      ),
                    ),
                  );
                }
                return LayoutBuilder(
                  builder: (context, space) {
                    final size = applyBoxFit(
                      BoxFit.contain,
                      Size(frame.width.toDouble(), frame.height.toDouble()),
                      space.biggest,
                    ).destination;
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        Center(
                          child: SizedBox.fromSize(
                            size: size,
                            child: MonitorSurface(
                              enabled: preview.directControl,
                              onTouch: widget.onPointerDown,
                              send: controller.monitorPointer,
                              child: RawImage(
                                image: frame,
                                fit: BoxFit.fill,
                                filterQuality: FilterQuality.low,
                              ),
                            ),
                          ),
                        ),
                        if (!preview.directControl)
                          const Align(
                            alignment: Alignment.bottomCenter,
                            child: ColoredBox(
                              color: Colors.black87,
                              child: Padding(
                                padding: EdgeInsets.all(8),
                                child: Text(
                                  'Actualiza la app de Windows para tocar el monitor.',
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                );
              },
            );
            return Column(
              children: [
                if (!landscape)
                  Row(
                    children: [
                      controls,
                      const Expanded(
                        child: Text('Gira el dispositivo para ampliar'),
                      ),
                    ],
                  ),
                Expanded(
                  child: landscape
                      ? Row(
                          children: [
                            Expanded(child: display),
                            controls,
                          ],
                        )
                      : display,
                ),
                if (_typing)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: viewport.maxHeight * .65,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: widget.keyboard(
                        () => setState(() => _typing = false),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

typedef MonitorPointer = void Function(
  String phase,
  int x,
  int y, {
  int? delta,
});

class MonitorSurface extends StatefulWidget {
  const MonitorSurface({
    super.key,
    required this.enabled,
    required this.send,
    required this.onTouch,
    required this.child,
  });

  final bool enabled;
  final MonitorPointer send;
  final VoidCallback onTouch;
  final Widget child;

  @override
  State<MonitorSurface> createState() => _MonitorSurfaceState();
}

class _MonitorSurfaceState extends State<MonitorSurface> {
  final _fingers = <int>{};
  Offset _origin = Offset.zero;
  Offset _latest = Offset.zero;
  Size _size = Size.zero;
  Timer? _hold;
  Timer? _move;
  bool _dragging = false;
  bool _scrolling = false;
  bool _rightClicked = false;
  double _wheel = 0;

  void _send(String phase, Offset at, {int? delta}) {
    int coordinate(double value, double limit) =>
        (65535 * (value / limit).clamp(0.0, 1.0)).round();
    if (!widget.enabled || _size.isEmpty) return;
    widget.send(
      phase,
      coordinate(at.dx, _size.width),
      coordinate(at.dy, _size.height),
      delta: delta,
    );
  }

  void _down(PointerDownEvent event) {
    if (!widget.enabled) return;
    _fingers.add(event.pointer);
    if (_fingers.length == 1) {
      widget.onTouch();
      _origin = _latest = event.localPosition;
      _rightClicked = event.buttons & kSecondaryButton != 0;
      if (_rightClicked) {
        _send('right', _origin);
      } else {
        _hold = Timer(const Duration(milliseconds: 420), () {
          _rightClicked = true;
          _send('right', _latest);
        });
      }
    } else {
      _hold?.cancel();
      _move?.cancel();
      _move = null;
      if (_dragging) _send('up', _latest);
      _dragging = false;
      _scrolling = true;
    }
  }

  void _moved(PointerMoveEvent event) {
    if (!_fingers.contains(event.pointer)) return;
    _latest = event.localPosition;
    if (_scrolling) {
      if (_fingers.length < 2) return;
      _wheel += event.delta.dy / _fingers.length;
      final steps = (_wheel / 24).truncate();
      if (steps != 0) {
        _wheel -= steps * 24;
        _send('scroll', _latest, delta: steps * 120);
      }
      return;
    }
    if (_rightClicked) return;
    if (!_dragging) {
      if ((_latest - _origin).distance < 8) return;
      _hold?.cancel();
      _dragging = true;
      _send('down', _origin);
    }
    _move ??= Timer(const Duration(milliseconds: 16), () {
      _move = null;
      _send('move', _latest);
    });
  }

  void _up(PointerEvent event, {required bool canceled}) {
    if (!_fingers.remove(event.pointer) || _fingers.isNotEmpty) return;
    _hold?.cancel();
    _move?.cancel();
    _move = null;
    if (_dragging) {
      _send(canceled ? 'cancel' : 'up', event.localPosition);
    } else if (!canceled && !_rightClicked && !_scrolling) {
      _send('click', event.localPosition);
    }
    _dragging = _scrolling = _rightClicked = false;
    _wheel = 0;
  }

  @override
  void dispose() {
    _hold?.cancel();
    _move?.cancel();
    if (_dragging) _send('cancel', _latest);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _size = constraints.biggest;
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _moved,
        onPointerUp: (event) => _up(event, canceled: false),
        onPointerCancel: (event) => _up(event, canceled: true),
        child: widget.child,
      );
    },
  );
}
