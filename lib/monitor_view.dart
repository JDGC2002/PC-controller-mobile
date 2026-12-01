import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'controller.dart';
import 'remote_shortcuts.dart';

class MonitorView extends StatefulWidget {
  const MonitorView({
    super.key,
    required this.controller,
    required this.keyboard,
    required this.resetKeyboard,
  });

  final Controller controller;
  final Widget Function(VoidCallback close) keyboard;
  final VoidCallback resetKeyboard;

  @override
  State<MonitorView> createState() => _MonitorViewState();
}

class _MonitorViewState extends State<MonitorView> {
  static const _platform = MethodChannel('pc_controller/platform');
  static const _buttonSize = 48.0;
  late final Listenable _state;
  bool _typing = false;
  (int, int)? _viewport;
  Timer? _resize;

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
    _resize?.cancel();
    if (widget.controller.screenPreview.active) {
      widget.controller.togglePreview();
    }
    unawaited(_setFullscreen(false));
    super.dispose();
  }

  void _measureViewport(BoxConstraints space, double pixelRatio) {
    if (space.maxWidth <= 0 ||
        space.maxHeight <= 0 ||
        !space.hasBoundedWidth ||
        !space.hasBoundedHeight)
      return;
    int pixels(double value) =>
        ((value * pixelRatio / 32).ceil() * 32).clamp(128, 1920);
    final next = (pixels(space.maxWidth), pixels(space.maxHeight));
    if (_viewport == next) return;
    _viewport = next;
    _resize?.cancel();
    _resize = Timer(const Duration(milliseconds: 180), () {
      widget.controller.updatePreviewViewport(next.$1, next.$2);
    });
  }

  Widget _mediaMenu(Controller controller) => SizedBox.square(
    dimension: _buttonSize,
    child: MenuAnchor(
      builder: (context, menu, child) => IconButton(
        tooltip: 'Volumen y reproducción',
        icon: const Icon(Icons.volume_up_outlined),
        onPressed: controller.connected
            ? () {
                if (menu.isOpen) {
                  menu.close();
                } else {
                  menu.open();
                }
              }
            : null,
      ),
      menuChildren: [
        for (final action in [
          MediaShortcut.volumeDown,
          MediaShortcut.volumeUp,
          MediaShortcut.mute,
          MediaShortcut.playPause,
          MediaShortcut.previous,
          MediaShortcut.next,
        ])
          MenuItemButton(
            closeOnActivate: false,
            onPressed: controller.connected
                ? () => controller.media(action.command)
                : null,
            leadingIcon: Icon(action.icon),
            child: Text(action.label),
          ),
      ],
    ),
  );

  Widget _displayMenu(Controller controller) => SizedBox.square(
    dimension: _buttonSize,
    child: PopupMenuButton<String>(
      tooltip: 'Elegir monitor',
      icon: const Icon(Icons.desktop_windows_outlined),
      enabled: controller.connected,
      onSelected: (id) {
        widget.resetKeyboard();
        if (id.isEmpty) {
          controller.refreshDisplays();
        } else {
          controller.selectDisplay(id);
        }
      },
      itemBuilder: (context) {
        final preview = controller.screenPreview;
        return [
          for (final display in preview.displays)
            CheckedPopupMenuItem(
              value: display.id,
              checked: display.id == preview.selectedDisplay,
              child: Text(
                '${display.label}  ${display.width} × ${display.height}',
              ),
            ),
          if (preview.otherDisplaysBlocked)
            const PopupMenuItem<String>(
              enabled: false,
              child: Text('Autoriza otros monitores en Windows.'),
            ),
          const PopupMenuItem(value: '', child: Text('Actualizar monitores')),
        ];
      },
    ),
  );

  Widget _navigation({required bool landscape, required bool compact}) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        Widget button(NavigationShortcut shortcut) => SizedBox.square(
          dimension: _buttonSize,
          child: shortcut.button(
            controller.connected
                ? () {
                    widget.resetKeyboard();
                    controller.shortcut(shortcut.command);
                  }
                : null,
          ),
        );
        final tabs = NavigationShortcut.tabsAndWindows.map(button).toList();
        final browser = NavigationShortcut.browser.map(button).toList();
        if (landscape) {
          return SingleChildScrollView(
            child: Wrap(children: [...tabs, ...browser]),
          );
        }
        if (compact) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [...tabs, ...browser]),
          );
        }
        return Wrap(
          alignment: WrapAlignment.center,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: tabs),
            Row(mainAxisSize: MainAxisSize.min, children: browser),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final preview = controller.screenPreview;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, viewport) {
            final landscape =
                viewport.maxWidth > viewport.maxHeight + keyboardInset;
            final shortcutCount =
                NavigationShortcut.tabsAndWindows.length +
                NavigationShortcut.browser.length;
            final oneColumn =
                landscape &&
                viewport.maxHeight >= (shortcutCount + 4) * _buttonSize + 1;
            final controls = Wrap(
              children: [
                SizedBox.square(
                  dimension: _buttonSize,
                  child: IconButton(
                    tooltip: 'Salir del modo monitor',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
                ListenableBuilder(
                  listenable: controller,
                  builder: (_, _) => _mediaMenu(controller),
                ),
                ListenableBuilder(
                  listenable: controller,
                  builder: (_, _) => preview.enhanced
                      ? _displayMenu(controller)
                      : const SizedBox.shrink(),
                ),
                SizedBox.square(
                  dimension: _buttonSize,
                  child: IconButton(
                    tooltip: 'Teclado del monitor',
                    icon: const Icon(Icons.keyboard_outlined),
                    onPressed: () => setState(() => _typing = !_typing),
                  ),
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
                final request = preview.requestId;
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
                              key: ValueKey(request),
                              enabled: preview.directControl,
                              onTouch: widget.resetKeyboard,
                              send: (phase, x, y, {delta}) {
                                if (preview.requestId == request)
                                  controller.monitorPointer(
                                    phase,
                                    x,
                                    y,
                                    delta: delta,
                                  );
                              },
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
            final monitor = LayoutBuilder(
              builder: (context, space) => Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, area) {
                        _measureViewport(
                          area,
                          MediaQuery.devicePixelRatioOf(context),
                        );
                        return display;
                      },
                    ),
                  ),
                  if (_typing)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: space.maxHeight * .65,
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: widget.keyboard(
                          () => setState(() => _typing = false),
                        ),
                      ),
                    ),
                ],
              ),
            );
            final navigation = _navigation(
              landscape: landscape,
              compact: viewport.maxHeight < 260 || viewport.maxWidth < 192,
            );
            if (landscape) {
              return Row(
                children: [
                  Expanded(child: monitor),
                  SizedBox(
                    width: (oneColumn ? 1 : 2) * _buttonSize,
                    child: Column(
                      children: [
                        controls,
                        const Divider(height: 1),
                        Expanded(child: navigation),
                      ],
                    ),
                  ),
                ],
              );
            }
            return Column(
              children: [
                Row(
                  children: [
                    controls,
                    const Expanded(
                      child: Text('Gira el dispositivo para ampliar'),
                    ),
                  ],
                ),
                navigation,
                Expanded(child: monitor),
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
