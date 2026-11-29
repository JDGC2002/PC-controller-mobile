import 'dart:async';

import 'package:flutter/material.dart';

import 'controller.dart';

void main() => runApp(const PcControllerApp());

class PcControllerApp extends StatelessWidget {
  const PcControllerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'PC Controller',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF9DD5BE),
        brightness: Brightness.dark,
      ),
      scaffoldBackgroundColor: const Color(0xFF101614),
      useMaterial3: true,
    ),
    home: const Home(),
  );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  late final Controller controller;

  @override
  void initState() {
    super.initState();
    controller = Controller();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) controller.setForeground(true);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      controller.setForeground(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    super.dispose();
  }

  Future<void> _manual() async {
    final result = await showDialog<Pc>(
      context: context,
      builder: (_) => const _Manual(),
    );
    if (mounted && result != null) unawaited(controller.connect(result));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: Text(
          controller.connected ? controller.target!.name : 'PC Controller',
        ),
        actions: [
          if (controller.connected || controller.connecting)
            IconButton(
              tooltip: 'Desconectar',
              onPressed: controller.disconnect,
              icon: const Icon(Icons.link_off),
            )
          else
            IconButton(
              tooltip: 'Buscar equipos',
              onPressed: controller.discover,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: SafeArea(
        child: controller.connected
            ? Remote(controller: controller)
            : _devices(context),
      ),
    ),
  );

  Widget _devices(BuildContext context) {
    final code = controller.comparison;
    final endpoints = <String, Pc>{
      for (final item in controller.saved) item.pc.endpoint: item.pc,
      for (final item in controller.nearby.values) item.endpoint: item,
    };
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Equipos', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text(
          'Abre PC Controller en Windows y conecta los dos dispositivos a tu red local.',
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        if (controller.connecting) const LinearProgressIndicator(),
        if (controller.connecting || controller.notice != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              controller.notice ??
                  (code == null
                      ? 'Contactando al PC…'
                      : 'Compara el código y acepta la solicitud en Windows.'),
            ),
          ),
        if (code != null)
          SelectableText(
            code,
            style: const TextStyle(
              fontSize: 22,
              letterSpacing: 1.4,
              fontWeight: FontWeight.w700,
            ),
          ),
        for (final pc in endpoints.values)
          Card(
            child: ListTile(
              leading: const Icon(Icons.desktop_windows_outlined),
              title: Text(pc.name),
              subtitle: Text(controller.isSaved(pc) ? 'Vinculado' : pc.host),
              onTap: controller.connecting
                  ? null
                  : () => controller.connect(pc),
              trailing: controller.isSaved(pc)
                  ? PopupMenuButton<String>(
                      tooltip: 'Opciones del equipo',
                      onSelected: (value) {
                        if (value == 'wake') {
                          unawaited(controller.wake(pc));
                        } else {
                          unawaited(controller.forget(pc));
                        }
                      },
                      itemBuilder: (context) => [
                        if (controller.canWake(pc))
                          const PopupMenuItem(
                            value: 'wake',
                            child: Text('Enviar señal de encendido'),
                          ),
                        const PopupMenuItem(
                          value: 'forget',
                          child: Text('Olvidar equipo'),
                        ),
                      ],
                    )
                  : const Icon(Icons.chevron_right),
            ),
          ),
        if (endpoints.isEmpty && !controller.connecting)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Text('Aún no aparece ningún PC.'),
          ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: controller.connecting ? null : _manual,
          icon: const Icon(Icons.add),
          label: const Text('Conectar por dirección IP'),
        ),
      ],
    );
  }
}

class _Manual extends StatefulWidget {
  const _Manual();
  @override
  State<_Manual> createState() => _ManualState();
}

class _ManualState extends State<_Manual> {
  final field = TextEditingController();
  String? error;

  void submit() {
    final value = field.text.trim();
    final uri = Uri.tryParse('wss://$value');
    if (uri == null ||
        uri.host.isEmpty ||
        uri.path.isNotEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      setState(() => error = 'Introduce una IP válida con puerto opcional.');
      return;
    }
    Navigator.pop(
      context,
      Pc(uri.host, uri.host, uri.hasPort ? uri.port : 45873),
    );
  }

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Conectar por IP'),
    content: TextField(
      controller: field,
      autofocus: true,
      autocorrect: false,
      decoration: InputDecoration(
        labelText: 'Dirección del PC',
        hintText: '192.168.1.20',
        errorText: error,
      ),
      onSubmitted: (_) => submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: submit, child: const Text('Solicitar acceso')),
    ],
  );
}

class Remote extends StatefulWidget {
  const Remote({super.key, required this.controller});
  final Controller controller;

  @override
  State<Remote> createState() => _RemoteState();
}

class _RemoteState extends State<Remote> {
  int panel = 0;

  Future<void> _keyboard() async {
    final value = await showDialog<String>(
      context: context,
      builder: (context) => const _Keyboard(),
    );
    if (value != null && value.isNotEmpty) widget.controller.text(value);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(
                value: 0,
                label: Text('Touchpad'),
                icon: Icon(Icons.touch_app_outlined),
              ),
              ButtonSegment(
                value: 1,
                label: Text('Multimedia'),
                icon: Icon(Icons.music_note_outlined),
              ),
              ButtonSegment(
                value: 2,
                label: Text('Más'),
                icon: Icon(Icons.apps),
              ),
            ],
            selected: {panel},
            onSelectionChanged: (value) => setState(() => panel = value.first),
          ),
          if (c.notice != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                c.notice!,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          const SizedBox(height: 12),
          if (panel == 0) ...[
            Expanded(child: TouchSurface(controller: c)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => c.button('left'),
                    child: const Text('Clic izquierdo'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => c.button('right'),
                    child: const Text('Clic derecho'),
                  ),
                ),
              ],
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: _keyboard,
                    icon: const Icon(Icons.keyboard_outlined),
                    label: const Text('Escribir'),
                  ),
                  for (final (label, key) in [
                    ('Enter', 'enter'),
                    ('Tab', 'tab'),
                    ('Esc', 'escape'),
                    ('Borrar', 'backspace'),
                    ('←', 'left'),
                    ('↑', 'up'),
                    ('↓', 'down'),
                    ('→', 'right'),
                  ])
                    TextButton(onPressed: () => c.key(key), child: Text(label)),
                ],
              ),
            ),
          ] else if (panel == 1)
            Expanded(
              child: ListView(
                children: [
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    children: [
                      for (final (label, icon, action) in [
                        ('Anterior', Icons.skip_previous, 'previous'),
                        ('Reproducir / pausar', Icons.play_arrow, 'playPause'),
                        ('Siguiente', Icons.skip_next, 'next'),
                        ('Bajar volumen', Icons.volume_down, 'volumeDown'),
                        ('Silenciar', Icons.volume_off, 'mute'),
                        ('Subir volumen', Icons.volume_up, 'volumeUp'),
                      ])
                        IconButton.filledTonal(
                          tooltip: label,
                          onPressed: () => c.media(action),
                          icon: Icon(icon),
                        ),
                    ],
                  ),
                  SwitchListTile(
                    title: const Text('Usar botones de volumen del teléfono'),
                    value: c.volumeButtons,
                    onChanged: c.setVolumeButtons,
                  ),
                ],
              ),
            )
          else
            Expanded(child: _MorePanel(controller: c)),
        ],
      ),
    );
  }
}

class _MorePanel extends StatelessWidget {
  const _MorePanel({required this.controller});
  final Controller controller;

  @override
  Widget build(BuildContext context) {
    final actionLabel = switch (controller.powerAction) {
      'shutdown' => 'Apagar',
      'restart' => 'Reiniciar',
      'sleep' => 'Suspender',
      _ => null,
    };
    return ListView(
      children: [
        Text(
          'Navegación y atajos',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final (label, value) in [
              ('Atrás', 'browserBack'),
              ('Adelante', 'browserForward'),
              ('Recargar', 'browserReload'),
              ('Nueva pestaña', 'newTab'),
              ('Siguiente pestaña', 'nextTab'),
              ('Cerrar pestaña', 'closeTab'),
              ('Diapositiva anterior', 'previousSlide'),
              ('Diapositiva siguiente', 'nextSlide'),
              ('Cambiar de app', 'switchApp'),
            ])
              OutlinedButton(
                onPressed: () => controller.shortcut(value),
                child: Text(label),
              ),
          ],
        ),
        const Divider(height: 26),
        Text('Portapapeles', style: Theme.of(context).textTheme.titleMedium),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: controller.sendClipboard,
              child: const Text('Enviar texto al PC'),
            ),
            OutlinedButton(
              onPressed: controller.receiveClipboard,
              child: const Text('Copiar texto del PC'),
            ),
          ],
        ),
        const Divider(height: 26),
        Text('Energía', style: Theme.of(context).textTheme.titleMedium),
        if (actionLabel != null) ...[
          Text(
            '¿$actionLabel ${controller.target!.name}? Guarda primero el trabajo abierto.',
          ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: () => controller.finishPower(confirmed: true),
                child: Text(actionLabel),
              ),
              TextButton(
                onPressed: () => controller.finishPower(confirmed: false),
                child: const Text('Cancelar'),
              ),
            ],
          ),
        ] else
          Wrap(
            spacing: 8,
            children: [
              for (final (label, value) in [
                ('Suspender', 'sleep'),
                ('Reiniciar', 'restart'),
                ('Apagar', 'shutdown'),
              ])
                OutlinedButton(
                  onPressed: () => controller.preparePower(value),
                  child: Text(label),
                ),
            ],
          ),
      ],
    );
  }
}

class _Keyboard extends StatefulWidget {
  const _Keyboard();
  @override
  State<_Keyboard> createState() => _KeyboardState();
}

class _KeyboardState extends State<_Keyboard> {
  final field = TextEditingController();
  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Escribir en el PC'),
    content: TextField(
      controller: field,
      autofocus: true,
      maxLength: 256,
      maxLines: 3,
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, field.text),
        child: const Text('Enviar'),
      ),
    ],
  );
}

class TouchSurface extends StatefulWidget {
  const TouchSurface({super.key, required this.controller});
  final Controller controller;

  @override
  State<TouchSurface> createState() => _TouchSurfaceState();
}

class _TouchSurfaceState extends State<TouchSurface> {
  final pointers = <int>{};
  Offset accumulated = Offset.zero;
  double wheel = 0;
  double travel = 0;
  bool multi = false;
  bool dragging = false;
  Timer? flush;
  Timer? hold;

  void sendMovement() {
    final x = accumulated.dx.truncate();
    final y = accumulated.dy.truncate();
    if (x != 0 || y != 0) widget.controller.move(x, y);
    accumulated -= Offset(x.toDouble(), y.toDouble());
    final steps = (wheel / 20).truncate();
    if (steps != 0) widget.controller.scroll(steps * 120);
    wheel -= steps * 20;
  }

  void queueMovement() {
    flush ??= Timer(const Duration(milliseconds: 16), () {
      flush = null;
      sendMovement();
    });
  }

  void down(PointerDownEvent event) {
    pointers.add(event.pointer);
    if (pointers.length == 1) {
      travel = 0;
      multi = false;
      accumulated = Offset.zero;
      wheel = 0;
      hold = Timer(const Duration(milliseconds: 380), () {
        if (pointers.length == 1 && travel < 7) {
          dragging = true;
          widget.controller.button('left', 'down');
        }
      });
    } else {
      hold?.cancel();
      sendMovement();
      accumulated = Offset.zero;
      multi = true;
    }
  }

  void move(PointerMoveEvent event) {
    if (!pointers.contains(event.pointer)) return;
    travel += event.delta.distance;
    if (travel >= 7) hold?.cancel();
    if (multi) {
      if (pointers.length >= 2 && !dragging) wheel += event.delta.dy / 2;
    } else if (travel >= 7 || dragging) {
      accumulated += event.delta * 1.35;
    }
    queueMovement();
  }

  void up(int pointer, {bool canceled = false}) {
    if (!pointers.remove(pointer) || pointers.isNotEmpty) return;
    hold?.cancel();
    flush?.cancel();
    flush = null;
    sendMovement();
    if (dragging) {
      widget.controller.button('left', 'up');
    } else if (!canceled && travel < 7) {
      widget.controller.button(multi ? 'right' : 'left');
    }
    dragging = false;
  }

  @override
  void dispose() {
    hold?.cancel();
    flush?.cancel();
    if (dragging) widget.controller.button('left', 'up');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: down,
      onPointerMove: move,
      onPointerUp: (event) => up(event.pointer),
      onPointerCancel: (event) => up(event.pointer, canceled: true),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color.surfaceContainerHigh,
          border: Border.all(color: color.outlineVariant),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Center(
          child: Text(
            'Desliza para mover el cursor',
            style: TextStyle(color: color.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}
