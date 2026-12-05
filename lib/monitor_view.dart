import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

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
  bool _showPreviews = true;
  bool _showQuickActions = true;
  (int, int)? _viewport;
  Timer? _resize;
  Timer? _thumbnailTimer;
  int _thumbnailIndex = 0;

  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    _state = Listenable.merge([
      controller,
      controller.screenPreview,
      controller.screenPreview.audio,
    ]);
    unawaited(_setFullscreen(true));
    controller.togglePreview();
    _thumbnailTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) {
      final preview = controller.screenPreview;
      if (_typing ||
          !_showPreviews ||
          !preview.active ||
          !preview.thumbnailsSupported ||
          preview.displays.length < 2)
        return;
      controller.requestMonitorThumbnail(
        preview.batchThumbnails
            ? null
            : preview.displays[_thumbnailIndex++ % preview.displays.length].id,
      );
    });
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
    _thumbnailTimer?.cancel();
    widget.controller.stopPreview();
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
        if (controller.screenPreview.audio.supported)
          MenuItemButton(
            leadingIcon: Icon(
              controller.screenPreview.audio.active
                  ? Icons.headset_off
                  : Icons.headphones,
            ),
            closeOnActivate: false,
            onPressed: controller.screenPreview.image == null
                ? null
                : controller.toggleMonitorAudio,
            child: Text(
              controller.screenPreview.audio.active
                  ? 'Dejar de escuchar el PC'
                  : 'Escuchar sonido del PC',
            ),
          ),
        if (controller.screenPreview.audio.error case final error?)
          MenuItemButton(child: Text(error)),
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

  Future<void> _adaptDisplay(Controller controller) async {
    final preview = controller.screenPreview;
    final request = preview.requestId;
    final status = preview.displayAdaptation?['status'];
    if (status == 'trial' || status == 'kept') {
      controller.adaptDisplay('restore');
      return;
    }
    controller.adaptDisplay('offer');
    await showDialog<void>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: preview,
        builder: (context, _) {
          final active = preview.active && preview.requestId == request;
          final state = active ? preview.displayAdaptation : null;
          final status = state?['status'];
          return AlertDialog(
            scrollable: true,
            title: const Text('Adaptar pantalla del PC'),
            content: Text(switch (status) {
              'offered' =>
                'Actual  ${state?['current']}\nPropuesta  ${state?['proposed']}\n\n'
                    '${(state?['adaptedCount'] as int? ?? 1) > 1 ? 'El cambio abarca ${state?['adaptedCount']} monitores compatibles. ' : ''}'
                    'Windows volverá al modo anterior al salir de esta vista.',
              'trial' =>
                'Prueba activa · ${preview.trialSeconds} s para confirmar.',
              _ =>
                state?['message'] as String? ??
                    (active
                        ? 'Buscando un modo compatible…'
                        : 'El monitor se desconectó.'),
            }),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cerrar'),
              ),
              if (status == 'offered')
                FilledButton(
                  onPressed: () {
                    controller.adaptDisplay('apply');
                    preview.updateDisplayAdaptation({
                      'id': request,
                      'status': 'applying',
                      'message': 'Aplicando el modo temporal…',
                    });
                  },
                  child: const Text('Probar'),
                ),
              if (status == 'trial')
                FilledButton(
                  onPressed: () {
                    controller.adaptDisplay('keep');
                    Navigator.pop(context);
                  },
                  child: const Text('Conservar mientras uso el monitor'),
                ),
            ],
          );
        },
      ),
    );
  }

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

  Widget _displayStrip(Controller controller) => ListenableBuilder(
    listenable: _state,
    builder: (context, _) {
      final preview = controller.screenPreview;
      if (!preview.active || preview.displays.length < 2)
        return const SizedBox.shrink();
      final colors = Theme.of(context).colorScheme;
      return SizedBox(
        height: 62,
        child: ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          scrollDirection: Axis.horizontal,
          itemCount: preview.displays.length,
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (context, index) {
            final display = preview.displays[index];
            final selected = display.id == preview.selectedDisplay;
            final image = preview.thumbnail(display.id);
            return Semantics(
              selected: selected,
              child: Tooltip(
                message: display.label,
                child: Material(
                  color: colors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                    side: BorderSide(
                      color: selected ? colors.primary : colors.outlineVariant,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: controller.connected && !selected
                        ? () {
                            widget.resetKeyboard();
                            controller.selectDisplay(display.id);
                          }
                        : null,
                    child: SizedBox(
                      width: 94,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (image != null)
                            Image.memory(
                              image,
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) =>
                                  const Icon(Icons.desktop_windows_outlined),
                            )
                          else
                            const Icon(
                              Icons.desktop_windows_outlined,
                              size: 22,
                            ),
                          Align(
                            alignment: Alignment.bottomRight,
                            child: ColoredBox(
                              color: selected ? colors.primary : Colors.black87,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                child: Text(
                                  '${display.index}',
                                  style: TextStyle(
                                    color: selected
                                        ? colors.onPrimary
                                        : Colors.white,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
    },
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
        final music = [
          for (final action in [
            MediaShortcut.previous,
            MediaShortcut.playPause,
            MediaShortcut.next,
          ])
            SizedBox.square(
              dimension: _buttonSize,
              child: IconButton(
                tooltip: action.label,
                icon: Icon(action.icon, size: 21),
                onPressed: controller.connected
                    ? () => controller.media(action.command)
                    : null,
              ),
            ),
        ];
        if (landscape) {
          return SingleChildScrollView(
            child: Column(
              children: [
                Row(mainAxisSize: MainAxisSize.min, children: music),
                const Divider(height: 1),
                Wrap(children: [...tabs, ...browser]),
              ],
            ),
          );
        }
        if (compact) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [...tabs, ...browser, ...music]),
          );
        }
        return Wrap(
          alignment: WrapAlignment.center,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: tabs),
            Row(mainAxisSize: MainAxisSize.min, children: browser),
            Row(mainAxisSize: MainAxisSize.min, children: music),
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
                  listenable: _state,
                  builder: (_, _) => _mediaMenu(controller),
                ),
                ListenableBuilder(
                  listenable: controller,
                  builder: (_, _) => preview.enhanced
                      ? _displayMenu(controller)
                      : const SizedBox.shrink(),
                ),
                ListenableBuilder(
                  listenable: _state,
                  builder: (_, _) {
                    final status = preview.displayAdaptation?['status'];
                    final adapted = status == 'trial' || status == 'kept';
                    return preview.adaptable
                        ? SizedBox.square(
                            dimension: _buttonSize,
                            child: IconButton(
                              tooltip: adapted
                                  ? 'Restaurar resolución del PC'
                                  : 'Adaptar pantalla del PC',
                              isSelected: adapted,
                              icon: const _DisplaySizeIcon(contracting: false),
                              selectedIcon: const _DisplaySizeIcon(
                                contracting: true,
                              ),
                              onPressed:
                                  preview.image == null || status == 'applying'
                                  ? null
                                  : () => _adaptDisplay(controller),
                            ),
                          )
                        : const SizedBox.shrink();
                  },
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
                return _ZoomableMonitor(
                  key: ValueKey((request, preview.selection)),
                  controller: controller,
                  request: request,
                  selection: preview.selection,
                  frame: frame,
                  onTouch: widget.resetKeyboard,
                );
              },
            );
            final monitor = LayoutBuilder(
              builder: (context, space) => Column(
                children: [
                  if (!_typing && space.maxHeight >= 170)
                    ListenableBuilder(
                      listenable: preview,
                      builder: (_, _) => preview.displays.length < 2
                          ? const SizedBox.shrink()
                          : Column(
                              children: [
                                _PanelHandle(
                                  vertical: true,
                                  expanded: _showPreviews,
                                  label: _showPreviews
                                      ? 'Ocultar miniaturas'
                                      : 'Mostrar miniaturas',
                                  onChange: (visible) =>
                                      setState(() => _showPreviews = visible),
                                ),
                                if (_showPreviews) _displayStrip(controller),
                              ],
                            ),
                    ),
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
                  _PanelHandle(
                    vertical: false,
                    expanded: _showQuickActions,
                    label: _showQuickActions
                        ? 'Ocultar accesos rápidos'
                        : 'Mostrar accesos rápidos',
                    onChange: (visible) =>
                        setState(() => _showQuickActions = visible),
                  ),
                  if (_showQuickActions)
                    SizedBox(
                      width: 3 * _buttonSize,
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

class _PanelHandle extends StatefulWidget {
  const _PanelHandle({
    required this.vertical,
    required this.expanded,
    required this.label,
    required this.onChange,
  });

  final bool vertical;
  final bool expanded;
  final String label;
  final ValueChanged<bool> onChange;

  @override
  State<_PanelHandle> createState() => _PanelHandleState();
}

class _PanelHandleState extends State<_PanelHandle> {
  double _travel = 0;

  void _start(DragStartDetails _) => _travel = 0;
  void _update(DragUpdateDetails event) => _travel += event.primaryDelta ?? 0;
  void _end(DragEndDetails event) {
    final velocity = event.primaryVelocity ?? 0;
    if (_travel.abs() < 16 && velocity.abs() < 100) return;
    final positive = (_travel.abs() >= 16 ? _travel : velocity) > 0;
    widget.onChange(widget.vertical ? positive : !positive);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.label,
    child: Tooltip(
      message: widget.label,
      excludeFromSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onChange(!widget.expanded),
        onVerticalDragStart: widget.vertical ? _start : null,
        onVerticalDragUpdate: widget.vertical ? _update : null,
        onVerticalDragEnd: widget.vertical ? _end : null,
        onHorizontalDragStart: widget.vertical ? null : _start,
        onHorizontalDragUpdate: widget.vertical ? null : _update,
        onHorizontalDragEnd: widget.vertical ? null : _end,
        child: SizedBox(
          width: widget.vertical ? 84 : 24,
          height: widget.vertical ? 24 : 76,
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                widget.vertical
                    ? (widget.expanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down)
                    : (widget.expanded
                          ? Icons.chevron_right
                          : Icons.chevron_left),
                size: 20,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _DisplaySizeIcon extends StatelessWidget {
  const _DisplaySizeIcon({required this.contracting});
  final bool contracting;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(24),
    painter: _DisplaySizePainter(
      IconTheme.of(context).color ?? Colors.white,
      contracting,
    ),
  );
}

class _DisplaySizePainter extends CustomPainter {
  const _DisplaySizePainter(this.color, this.contracting);
  final Color color;
  final bool contracting;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final center = size.center(Offset.zero);
    final inset = contracting ? 4.0 : 8.0;
    final arm = contracting ? -4.0 : 4.0;
    for (final x in [-1, 1]) {
      for (final y in [-1, 1]) {
        final corner = center + Offset(x * inset, y * inset);
        final path = Path()
          ..moveTo(corner.dx - x * arm, corner.dy)
          ..lineTo(corner.dx, corner.dy)
          ..lineTo(corner.dx, corner.dy - y * arm);
        canvas.drawPath(path, pen);
      }
    }
  }

  @override
  bool shouldRepaint(_DisplaySizePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.contracting != contracting;
}

const _fullMonitor = Rect.fromLTWH(0, 0, 1, 1);

class _ZoomableMonitor extends StatefulWidget {
  const _ZoomableMonitor({
    super.key,
    required this.controller,
    required this.request,
    required this.selection,
    required this.frame,
    required this.onTouch,
  });

  final Controller controller;
  final int request;
  final int selection;
  final ui.Image frame;
  final VoidCallback onTouch;

  @override
  State<_ZoomableMonitor> createState() => _ZoomableMonitorState();
}

class _ZoomableMonitorState extends State<_ZoomableMonitor> {
  double _zoom = 1;
  Offset _center = const Offset(.5, .5);
  Rect _requested = _fullMonitor;
  Size _area = Size.zero;
  Size _whole = Size.zero;
  int _revision = 0;
  Timer? _regionUpdate;
  bool _interacted = false;

  @override
  void initState() {
    super.initState();
    final preview = widget.controller.screenPreview;
    _center = preview.cursor ?? _center;
    final id = preview.selectedDisplay;
    if (id != null) {
      unawaited(
        widget.controller.restoreMonitorZoom(id).then((value) {
          if (mounted && !_interacted && value != null && value.isFinite) {
            setState(() => _zoom = value.clamp(1.0, 8.0));
          }
        }),
      );
    }
  }

  Rect _region(double zoom, Offset center) {
    double extent(double available, double full) =>
        math.min(1.0, available / (full * zoom));
    final width = extent(_area.width, _whole.width);
    final height = extent(_area.height, _whole.height);
    return Rect.fromLTWH(
      (center.dx - width / 2).clamp(0.0, 1 - width),
      (center.dy - height / 2).clamp(0.0, 1 - height),
      width,
      height,
    );
  }

  void _requestRegion(Rect desired) {
    if (desired == _requested) return;
    _requested = desired;
    _regionUpdate ??= Timer(const Duration(milliseconds: 70), () {
      _regionUpdate = null;
      final preview = widget.controller.screenPreview;
      if (preview.requestId == widget.request &&
          preview.selection == widget.selection) {
        widget.controller.updateMonitorRegion(_requested, ++_revision);
      }
    });
  }

  void _save() {
    final id = widget.controller.screenPreview.selectedDisplay;
    if (id != null) unawaited(widget.controller.rememberMonitorZoom(id, _zoom));
  }

  void _setZoom(double value, {Offset? focal}) {
    _interacted = true;
    final next = value.clamp(1.0, 8.0);
    final previous = _region(_zoom, _center);
    final anchor = focal == null
        ? (_zoom == 1 ? _center : previous.center)
        : previous.topLeft +
              Offset(focal.dx * previous.width, focal.dy * previous.height);
    final extent = _region(next, anchor).size;
    setState(() {
      _zoom = next;
      _center =
          anchor +
          (focal == null
              ? Offset.zero
              : Offset(
                  (.5 - focal.dx) * extent.width,
                  (.5 - focal.dy) * extent.height,
                ));
    });
    if (focal == null) _save();
  }

  @override
  void dispose() {
    _regionUpdate?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _area = constraints.biggest;
      if (_area.isEmpty) return const SizedBox.shrink();
      final preview = widget.controller.screenPreview;
      final display = preview.displays
          .where((item) => item.id == preview.selectedDisplay)
          .firstOrNull;
      final screen =
          preview.frameDisplaySize ??
          Size(
            (display?.width ?? widget.frame.width).toDouble(),
            (display?.height ?? widget.frame.height).toDouble(),
          );
      _whole = applyBoxFit(BoxFit.contain, screen, _area).destination;
      final region = _region(_zoom, _center);
      if (preview.regional) _requestRegion(region);
      final size = Size(
        _whole.width * region.width * _zoom,
        _whole.height * region.height * _zoom,
      );
      final received = preview.frameRegion;
      final stable =
          !preview.regional ||
          (preview.frameRevision == _revision && _regionUpdate == null);
      final firstZoom =
          (math.max(_area.width / _whole.width, _area.height / _whole.height) *
                  1.2)
              .clamp(1.6, 3.0);
      return Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: SizedBox.fromSize(
              size: size,
              child: MonitorSurface(
                enabled: preview.directControl,
                onTouch: widget.onTouch,
                onZoom: (factor, focal) =>
                    _setZoom(_zoom * factor, focal: focal),
                onZoomEnd: _save,
                send: (phase, x, y, {delta}) {
                  if (preview.requestId != widget.request ||
                      preview.selection != widget.selection) {
                    return;
                  }
                  if (!stable && phase != 'cancel' && phase != 'up') return;
                  widget.controller.monitorPointer(
                    phase,
                    ((region.left + region.width * x / 65535) * 65535).round(),
                    ((region.top + region.height * y / 65535) * 65535).round(),
                    delta: delta,
                  );
                },
                child: ClipRect(
                  child: CustomPaint(
                    painter: _MonitorImage(
                      widget.frame,
                      preview.overview,
                      received,
                      region,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: 6,
            bottom: 6,
            child: Material(
              color: Colors.black87,
              borderRadius: BorderRadius.circular(8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Ver todo',
                    icon: const Icon(Icons.fit_screen_outlined),
                    onPressed: _zoom == 1 ? null : () => _setZoom(1),
                  ),
                  IconButton(
                    tooltip: 'Reducir zoom',
                    icon: const Icon(Icons.remove),
                    onPressed: _zoom == 1 ? null : () => _setZoom(_zoom / 1.4),
                  ),
                  IconButton(
                    tooltip: 'Aumentar zoom',
                    icon: const Icon(Icons.add),
                    onPressed: _zoom >= 8
                        ? null
                        : () => _setZoom(_zoom == 1 ? firstZoom : _zoom * 1.4),
                  ),
                ],
              ),
            ),
          ),
          if (_zoom > 1)
            Positioned(
              left: 6,
              bottom: 6,
              child: Semantics(
                label: 'Minimapa del monitor',
                child: SizedBox(
                  width: math.min(112, _area.width * .33),
                  height: 44,
                  child: LayoutBuilder(
                    builder: (context, map) {
                      void reposition(Offset at) => setState(() {
                        _center = Offset(
                          (at.dx / map.maxWidth).clamp(0.0, 1.0),
                          (at.dy / map.maxHeight).clamp(0.0, 1.0),
                        );
                      });
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (event) => reposition(event.localPosition),
                        onPanUpdate: (event) => reposition(event.localPosition),
                        child: ColoredBox(
                          color: Colors.black87,
                          child: Stack(
                            children: [
                              Positioned(
                                left: region.left * map.maxWidth,
                                top: region.top * map.maxHeight,
                                width: region.width * map.maxWidth,
                                height: region.height * map.maxHeight,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Theme.of(context).colorScheme.primary
                                        .withValues(alpha: .28),
                                    border: Border.all(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary,
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _MonitorImage extends CustomPainter {
  const _MonitorImage(this.frame, this.overview, this.received, this.visible);
  final ui.Image frame;
  final ui.Image? overview;
  final Rect received;
  final Rect visible;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / visible.width;
    final y = size.height / visible.height;
    if (overview case final image? when received != _fullMonitor) {
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Rect.fromLTWH(-visible.left * x, -visible.top * y, x, y),
        Paint()..filterQuality = FilterQuality.low,
      );
    }
    canvas.drawImageRect(
      frame,
      Rect.fromLTWH(0, 0, frame.width.toDouble(), frame.height.toDouble()),
      Rect.fromLTWH(
        (received.left - visible.left) * x,
        (received.top - visible.top) * y,
        received.width * x,
        received.height * y,
      ),
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(_MonitorImage oldDelegate) =>
      oldDelegate.frame != frame ||
      oldDelegate.overview != overview ||
      oldDelegate.received != received ||
      oldDelegate.visible != visible;
}

class MonitorSurface extends StatefulWidget {
  const MonitorSurface({
    super.key,
    required this.enabled,
    required this.send,
    required this.onTouch,
    required this.child,
    this.onZoom,
    this.onZoomEnd,
  });

  final bool enabled;
  final MonitorPointer send;
  final VoidCallback onTouch;
  final Widget child;
  final void Function(double factor, Offset focal)? onZoom;
  final VoidCallback? onZoomEnd;

  @override
  State<MonitorSurface> createState() => _MonitorSurfaceState();
}

class _MonitorSurfaceState extends State<MonitorSurface> {
  final _fingers = <int, Offset>{};
  Offset _origin = Offset.zero;
  Offset _latest = Offset.zero;
  Size _size = Size.zero;
  Timer? _hold;
  Timer? _move;
  bool _dragging = false;
  bool _scrolling = false;
  bool _rightClicked = false;
  double _wheel = 0;
  double _distance = 0;
  Offset _midpoint = Offset.zero;
  Offset _pinchAxis = Offset.zero;
  bool _pinching = false;
  bool _multiDecided = false;
  bool _twoFingerTap = false;
  Duration _secondDown = Duration.zero;
  final _twoFingerOrigins = <int, Offset>{};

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
    if (!widget.enabled && widget.onZoom == null) return;
    _fingers[event.pointer] = event.localPosition;
    if (_fingers.length == 1) {
      widget.onTouch();
      _origin = _latest = event.localPosition;
      _rightClicked = event.buttons & kSecondaryButton != 0;
      if (_rightClicked) {
        _send('right', _origin);
      } else {
        _hold = Timer(const Duration(milliseconds: 260), () {
          _dragging = true;
          _send('down', _origin);
        });
      }
    } else {
      _hold?.cancel();
      _move?.cancel();
      _move = null;
      final interruptedDrag = _dragging;
      if (interruptedDrag) _send('cancel', _latest);
      _dragging = false;
      _scrolling = true;
      if (_fingers.length == 2 && !_multiDecided) {
        _twoFingerTap =
            !interruptedDrag && !_rightClicked && _twoFingerOrigins.isEmpty;
        _secondDown = event.timeStamp;
        _twoFingerOrigins.addAll(_fingers);
        final pair = _fingers.values.toList();
        _distance = (pair.first - pair.last).distance;
        _pinchAxis = _distance > 1
            ? (pair.first - pair.last) / _distance
            : Offset.zero;
        _midpoint = (pair.first + pair.last) / 2;
      } else {
        _twoFingerTap = false;
      }
    }
  }

  void _moved(PointerMoveEvent event) {
    if (!_fingers.containsKey(event.pointer)) return;
    _fingers[event.pointer] = event.localPosition;
    _latest = event.localPosition;
    if (_scrolling) {
      final origin = _twoFingerOrigins[event.pointer];
      if (origin != null && (event.localPosition - origin).distance > 8)
        _twoFingerTap = false;
      if (_fingers.length != 2) return;
      final pair = _fingers.values.toList();
      final distance = (pair.first - pair.last).distance;
      final midpoint = (pair.first + pair.last) / 2;
      if (!_multiDecided) {
        final separation = pair.first - pair.last;
        final radialChange =
            (separation.dx * _pinchAxis.dx +
                    separation.dy * _pinchAxis.dy -
                    _distance)
                .abs();
        if (widget.onZoom != null && radialChange >= 12 && _distance > 1) {
          _pinching = _multiDecided = true;
        } else if (widget.onZoom == null ||
            (midpoint - _midpoint).distance >= 14) {
          _multiDecided = true;
        } else {
          return;
        }
      }
      if (_pinching && _distance > 1) {
        widget.onZoom?.call(
          distance / _distance,
          Offset(
            (midpoint.dx / _size.width).clamp(0.0, 1.0),
            (midpoint.dy / _size.height).clamp(0.0, 1.0),
          ),
        );
        _distance = distance;
        return;
      }
      _wheel += event.delta.dy / 2;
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
    if (_fingers.remove(event.pointer) == null) return;
    final origin = _twoFingerOrigins[event.pointer];
    if (canceled ||
        (origin != null && (event.localPosition - origin).distance > 8))
      _twoFingerTap = false;
    if (_fingers.isNotEmpty) return;
    _hold?.cancel();
    _move?.cancel();
    _move = null;
    if (_dragging) {
      _send(canceled ? 'cancel' : 'up', event.localPosition);
    } else if (!canceled && !_rightClicked && !_scrolling) {
      _send('click', event.localPosition);
    } else if (_twoFingerTap &&
        !_multiDecided &&
        event.timeStamp - _secondDown <= const Duration(milliseconds: 300)) {
      _send('right', _midpoint);
    }
    _dragging = _scrolling = _rightClicked = false;
    if (_pinching) widget.onZoomEnd?.call();
    _pinching = _multiDecided = false;
    _twoFingerTap = false;
    _twoFingerOrigins.clear();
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
