import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout, kPrimaryButton;
import 'package:flutter/material.dart';

import 'controller.dart';
import 'monitor_view.dart';
import 'private_network_guide.dart';
import 'remote_shortcuts.dart';
import 'updates.dart';

void main() => runApp(const PcControllerApp());

class PcControllerApp extends StatelessWidget {
  const PcControllerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'PC Controller',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFFA8C9FF),
        brightness: Brightness.dark,
      ),
      scaffoldBackgroundColor: const Color(0xFF10141B),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF10141B),
        foregroundColor: Color(0xFFF4F6FA),
      ),
      dividerTheme: const DividerThemeData(color: Color(0xFF283241)),
      bottomSheetTheme: const BottomSheetThemeData(
        modalBackgroundColor: Color(0xFF151F2D),
        showDragHandle: true,
      ),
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

enum _HotspotAction { discover, connectByIp }

class _HomeState extends State<Home> with WidgetsBindingObserver {
  late final Controller controller;
  final _updates = AndroidUpdates();
  AndroidUpdate? _availableUpdate;
  int? _dismissedUpdate;
  bool _checkingUpdate = false;
  bool _downloadingUpdate = false;

  @override
  void initState() {
    super.initState();
    controller = Controller();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_checkUpdate());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      controller.setForeground(true);
      unawaited(_checkUpdate());
    }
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

  Future<void> _hotspotGuide() async {
    final isIos = defaultTargetPlatform == TargetPlatform.iOS;
    final action = await showDialog<_HotspotAction>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Compartir datos con el PC'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isIos
                  ? '1. En el iPhone, abre Ajustes → Compartir Internet y activa Permitir a otros conectarse.'
                  : '1. En el celular, activa Punto de acceso Wi-Fi.',
            ),
            const SizedBox(height: 8),
            const Text(
              '2. En Windows, conéctate a ese Wi-Fi y abre PC Controller.',
            ),
            const SizedBox(height: 8),
            const Text('3. Aquí toca Buscar mi PC y elige tu equipo.'),
            const SizedBox(height: 12),
            const Text(
              'Si no aparece, toca Conectar por IP y escribe lo que dice Dirección local en la app de Windows.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, _HotspotAction.connectByIp),
            child: const Text('Conectar por IP'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _HotspotAction.discover),
            child: const Text('Buscar mi PC'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _HotspotAction.discover:
        controller.discover();
      case _HotspotAction.connectByIp:
        await _manual();
    }
  }

  Future<void> _showPrivacy() async {
    final policy = await DefaultAssetBundle.of(context)
        .loadString('assets/privacidad.txt');
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Política de privacidad'),
        scrollable: true,
        content: SelectableText(policy.trim()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  void _updateMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _checkUpdate({bool manual = false}) async {
    if (!AndroidUpdates.available || _checkingUpdate) return;
    _checkingUpdate = true;
    try {
      final update = await _updates.check();
      if (!mounted) return;
      setState(() {
        _availableUpdate = update;
        if (manual) _dismissedUpdate = null;
      });
      if (manual && update == null)
        _updateMessage('Tienes la última versión disponible.');
    } on Exception {
      if (manual && mounted)
        _updateMessage('No se pudo consultar la versión. Inténtalo más tarde.');
    } finally {
      _checkingUpdate = false;
    }
  }

  Future<void> _installUpdate(AndroidUpdate update) async {
    if (_downloadingUpdate) return;
    setState(() => _downloadingUpdate = true);
    try {
      final opened = await _updates.downloadAndInstall(update);
      if (!opened && mounted) {
        _updateMessage(
          'Permite la instalación desde PC Controller, vuelve y toca Actualizar.',
        );
      }
    } on Exception {
      if (mounted)
        _updateMessage('No se pudo preparar el APK. Inténtalo más tarde.');
    } finally {
      if (mounted) setState(() => _downloadingUpdate = false);
    }
  }

  Future<void> _privateGuide([Pc? pc]) async {
    final result = await showModalBottomSheet<(Pc, Pc)>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (_) => PrivateNetworkGuide(controller: controller, pc: pc),
    );
    if (mounted && result != null) {
      unawaited(controller.addPrivateAddress(result.$1, result.$2));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        leadingWidth: 52,
        leading: Center(
          child: Image.asset(
            'assets/pc-controller.png',
            width: 30,
            height: 30,
            excludeFromSemantics: true,
          ),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              controller.connected ? controller.target!.name : 'PC Controller',
              overflow: TextOverflow.ellipsis,
            ),
            if (controller.connected && controller.activeRoute != null)
              Text(
                controller.activeRoute == RouteType.vpn ? 'Red privada' : 'LAN',
                style: Theme.of(context).textTheme.labelMedium,
              ),
          ],
        ),
        actions: [
          if (_availableUpdate case final AndroidUpdate update
              when controller.connected &&
                  update.versionCode != _dismissedUpdate)
            IconButton(
              tooltip: 'Actualizar a ${update.version}',
              onPressed: _downloadingUpdate
                  ? null
                  : () => _installUpdate(update),
              color: Theme.of(context).colorScheme.primary,
              icon: const Icon(Icons.system_update_alt),
            ),
          if (controller.connected)
            IconButton(
              tooltip: 'Guía de red privada',
              onPressed: () => _privateGuide(controller.target),
              icon: const Icon(Icons.vpn_lock_outlined),
            ),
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
            ? Remote(
                key: ValueKey(controller.sessionGeneration),
                controller: controller,
              )
            : _devices(context),
      ),
    ),
  );

  Widget _devices(BuildContext context) {
    final code = controller.comparison;
    final update = _availableUpdate;
    final endpoints = [
      for (final item in controller.saved) item.pc,
      for (final item in controller.nearby.values)
        if (!controller.hasSavedEndpoint(item)) item,
    ];
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Equipos', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text(
          'Conecta el PC y el celular a la misma red.',
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              onPressed: controller.connecting ? null : _hotspotGuide,
              icon: const Icon(Icons.wifi_tethering),
              label: const Text('Compartir datos'),
            ),
            TextButton.icon(
              onPressed: controller.connecting ? null : _privateGuide,
              icon: const Icon(Icons.vpn_lock_outlined),
              label: const Text('Configurar red privada'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (!controller.connecting &&
            update != null &&
            update.versionCode != _dismissedUpdate) ...[
          Text(
            'Actualización ${update.version} disponible',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(update.notes),
          if (_downloadingUpdate) const LinearProgressIndicator(),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: _downloadingUpdate
                    ? null
                    : () => _installUpdate(update),
                child: Text(_downloadingUpdate ? 'Descargando…' : 'Actualizar'),
              ),
              TextButton(
                onPressed: _downloadingUpdate
                    ? null
                    : () =>
                          setState(() => _dismissedUpdate = update.versionCode),
                child: const Text('Más tarde'),
              ),
            ],
          ),
          const Divider(),
        ],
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
        for (final pc in endpoints)
          Column(
            children: [
              ListTile(
                leading: const Icon(Icons.desktop_windows_outlined),
                title: Text(pc.name),
                subtitle: Text(
                  controller.isSaved(pc)
                      ? controller.privateRoute(pc) != null
                            ? 'Vinculado · Red privada guardada'
                            : 'Vinculado · ${pc.endpoint}'
                      : pc.host,
                ),
                onTap: controller.connecting
                    ? null
                    : () => controller.connect(pc),
                trailing: controller.isSaved(pc)
                    ? PopupMenuButton<String>(
                        tooltip: 'Opciones del equipo',
                        enabled: !controller.connecting,
                        onSelected: (value) {
                          if (value == 'wake') {
                            unawaited(controller.wake(pc));
                          } else if (value == 'private') {
                            unawaited(_privateGuide(pc));
                          } else {
                            unawaited(controller.forget(pc));
                          }
                        },
                        itemBuilder: (context) => [
                          const PopupMenuItem(
                            value: 'private',
                            child: Text('Configurar red privada'),
                          ),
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
              const Divider(height: 1),
            ],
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
        if (AndroidUpdates.available)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => _checkUpdate(manual: true),
              child: const Text('Buscar actualizaciones'),
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: _showPrivacy,
            child: const Text('Privacidad'),
          ),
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
    final pc = Pc.parseAddress(field.text);
    if (pc == null) {
      setState(() => error = 'Introduce una IP válida con puerto opcional.');
      return;
    }
    Navigator.pop(context, pc);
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
      FilledButton(onPressed: submit, child: const Text('Conectar')),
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
  Controller get controller => widget.controller;
  bool typing = false;
  final keyboard = GlobalKey<_KeyboardState>();

  void _openMonitor() {
    final connectedController = controller;
    final monitorKeyboard = GlobalKey<_KeyboardState>();
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => MonitorView(
            controller: connectedController,
            keyboard: (close) => _Keyboard(
              key: monitorKeyboard,
              controller: connectedController,
              onClose: close,
            ),
            resetKeyboard: () => monitorKeyboard.currentState?.resetInput(),
          ),
        ),
      ),
    );
  }

  void _sheet(BuildContext context, WidgetBuilder builder) {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        constraints: const BoxConstraints(maxWidth: 520),
        builder: builder,
      ),
    );
  }

  Future<void> _showPower() async {
    final target = controller;
    final generation = target.sessionGeneration;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 320),
      builder: (_) => _PowerPanel(controller: target, generation: generation),
    );
    if (target.sessionGeneration == generation) {
      target.finishPower(confirmed: false);
    }
  }

  Widget _icon(String label, IconData icon, VoidCallback onPressed) => Expanded(
    child: IconButton(
      tooltip: label,
      onPressed: onPressed,
      icon: Icon(icon, size: 21),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final colors = Theme.of(context).colorScheme;
    final quickActions = Padding(
      padding: const EdgeInsets.only(top: 4),
      child: LayoutBuilder(
        builder: (context, space) => Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: space.maxWidth / 2,
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () => setState(() => typing = true),
                    icon: const Icon(Icons.keyboard_outlined),
                    label: const Text(
                      'Teclado',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Portapapeles',
              onPressed: () =>
                  _sheet(context, (_) => _ClipboardPanel(controller: c)),
              icon: const Icon(Icons.content_paste),
            ),
            if (c.supportsVolumeButtons)
              IconButton(
                tooltip: c.volumeButtons
                    ? 'Desactivar botones físicos de volumen'
                    : 'Activar botones físicos de volumen',
                isSelected: c.volumeButtons,
                onPressed: () => c.setVolumeButtons(!c.volumeButtons),
                icon: const Icon(Icons.volume_up_outlined),
                selectedIcon: const Icon(Icons.volume_up),
                style: c.volumeButtons
                    ? IconButton.styleFrom(
                        backgroundColor: colors.secondaryContainer,
                        foregroundColor: colors.onSecondaryContainer,
                      )
                    : null,
              ),
            IconButton(
              tooltip: 'Energía',
              onPressed: _showPower,
              icon: const Icon(Icons.electric_bolt_outlined),
            ),
          ],
        ),
      ),
    );
    final grille = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(child: _HoldLeftButton(controller: c)),
            const SizedBox(height: 24, child: VerticalDivider(width: 1)),
            Expanded(
              child: TextButton(
                onPressed: () => c.button('right'),
                child: const Text('Derecho'),
              ),
            ),
          ],
        ),
        const Divider(height: 1),
        Row(
          children: [
            for (final shortcut in NavigationShortcut.browser)
              Expanded(
                child: shortcut.button(() => c.shortcut(shortcut.command)),
              ),
          ],
        ),
        const Divider(height: 1),
        Row(
          children: [
            for (final action in MediaShortcut.values) ...[
              if (action == MediaShortcut.mute)
                const SizedBox(height: 24, child: VerticalDivider(width: 1)),
              _icon(action.label, action.icon, () => c.media(action.command)),
            ],
          ],
        ),
        const Divider(height: 1),
        if (c.notice != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Semantics(
              liveRegion: true,
              child: Text(
                c.notice!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: LayoutBuilder(
        builder: (context, viewport) {
          final pad = Stack(
            fit: StackFit.expand,
            children: [
              Listener(
                onPointerDown: (_) => keyboard.currentState?.resetInput(),
                child: TouchSurface(controller: c),
              ),
              if (!typing)
                Positioned(
                  top: 0,
                  left: 4,
                  right: 4,
                  child: Row(
                    children: [
                      for (final shortcut in NavigationShortcut.tabsAndWindows)
                        Expanded(
                          child: shortcut.button(
                            () => c.shortcut(shortcut.command),
                          ),
                        ),
                      if (c.screenPreview.supported)
                        _icon(
                          'Ver pantalla',
                          Icons.monitor_outlined,
                          _openMonitor,
                        ),
                    ],
                  ),
                ),
            ],
          );
          if (typing) {
            return Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (viewport.maxHeight >= 176) Expanded(child: pad),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: viewport.maxHeight),
                  child: SingleChildScrollView(
                    child: _Keyboard(
                      key: keyboard,
                      controller: c,
                      onClose: () => setState(() => typing = false),
                    ),
                  ),
                ),
              ],
            );
          }
          if (viewport.maxWidth >= 500 &&
              viewport.maxWidth > viewport.maxHeight * 1.4) {
            return Row(
              children: [
                Expanded(child: pad),
                const SizedBox(width: 20),
                SizedBox(
                  width: 280,
                  child: Column(
                    children: [
                      Expanded(child: SingleChildScrollView(child: grille)),
                      quickActions,
                    ],
                  ),
                ),
              ],
            );
          }
          if (viewport.maxHeight < 415 ||
              MediaQuery.textScalerOf(context).scale(16) > 22) {
            return Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        SizedBox(
                          height: 180,
                          width: double.infinity,
                          child: pad,
                        ),
                        grille,
                      ],
                    ),
                  ),
                ),
                quickActions,
              ],
            );
          }
          return Column(
            children: [
              Expanded(child: pad),
              grille,
              quickActions,
            ],
          );
        },
      ),
    );
  }
}

class _ClipboardPanel extends StatelessWidget {
  const _ClipboardPanel({required this.controller});
  final Controller controller;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Portapapeles', style: Theme.of(context).textTheme.titleMedium),
        ListTile(
          leading: const Icon(Icons.upload_outlined),
          title: const Text('Enviar texto al PC'),
          onTap: () {
            Navigator.pop(context);
            unawaited(controller.sendClipboard());
          },
        ),
        ListTile(
          leading: const Icon(Icons.download_outlined),
          title: const Text('Copiar texto del PC'),
          onTap: () {
            Navigator.pop(context);
            controller.receiveClipboard();
          },
        ),
        if (controller.hasClipboardImages) ...[
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.add_photo_alternate_outlined),
            title: const Text('Enviar imagen al PC'),
            enabled: !controller.clipboardImageBusy,
            onTap: () {
              Navigator.pop(context);
              unawaited(controller.exchangeClipboardImage(send: true));
            },
          ),
          ListTile(
            leading: const Icon(Icons.image_outlined),
            title: const Text('Copiar imagen del PC'),
            enabled: !controller.clipboardImageBusy,
            onTap: () {
              Navigator.pop(context);
              unawaited(controller.exchangeClipboardImage(send: false));
            },
          ),
        ] else if (controller.supportsClipboardImages)
          const ListTile(
            leading: Icon(Icons.image_outlined),
            title: Text('Actualiza Windows a 0.8.0 para compartir imágenes.'),
          ),
      ],
    ),
  );
}

class _PowerPanel extends StatelessWidget {
  const _PowerPanel({required this.controller, required this.generation});
  final Controller controller;
  final int generation;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => _content(context),
  );

  Widget _content(BuildContext context) {
    final connected =
        controller.connected && controller.sessionGeneration == generation;
    final actionLabel = switch (controller.powerAction) {
      'shutdown' => 'Apagar',
      'restart' => 'Reiniciar',
      'sleep' => 'Suspender',
      _ => null,
    };
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        12 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Energía', style: Theme.of(context).textTheme.titleMedium),
          if (connected && actionLabel != null) ...[
            const SizedBox(height: 8),
            Text(
              '¿$actionLabel ${controller.target?.name ?? 'el PC'}? Guarda primero el trabajo abierto.',
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => controller.finishPower(confirmed: false),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: () {
                    controller.finishPower(confirmed: true);
                    Navigator.pop(context);
                  },
                  child: const Text('Confirmar'),
                ),
              ],
            ),
          ] else ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (final (label, value, icon) in [
                  ('Reiniciar', 'restart', Icons.restart_alt),
                  ('Suspender', 'sleep', Icons.dark_mode_outlined),
                  ('Apagar', 'shutdown', Icons.power_settings_new),
                ])
                  IconButton(
                    tooltip: label,
                    onPressed:
                        connected &&
                            controller.powerEnabled != false &&
                            !controller.powerPending
                        ? () => controller.preparePower(value)
                        : null,
                    icon: Icon(icon),
                  ),
              ],
            ),
            if (!connected)
              const Text('Se cerró la conexión con el PC.')
            else if (controller.powerEnabled == false)
              const Text(
                'Activa los controles de energía en PC Controller para Windows.',
              )
            else if (controller.powerPending)
              const LinearProgressIndicator(semanticsLabel: 'Esperando al PC')
            else if (controller.notice != null)
              Text(controller.notice!),
          ],
        ],
      ),
    );
  }
}

class _Keyboard extends StatefulWidget {
  const _Keyboard({super.key, required this.controller, required this.onClose});
  final Controller controller;
  final VoidCallback onClose;
  @override
  State<_Keyboard> createState() => _KeyboardState();
}

class _KeyboardState extends State<_Keyboard> {
  final field = TextEditingController();
  String _previousText = '';
  late bool _connected;

  @override
  void initState() {
    super.initState();
    _connected = widget.controller.connected;
    widget.controller.addListener(_connectionChanged);
    field.addListener(_sendChanges);
  }

  void _connectionChanged() {
    final connected = widget.controller.connected;
    if (_connected == connected) return;
    setState(() => _connected = connected);
    resetInput();
  }

  void _sendChanges() {
    final text = field.text;
    if (!_connected || text == _previousText) return;

    // Navigation and touchpad input reset the span tracked at the PC caret.
    final old = _previousText.characters.toList(growable: false);
    final updated = text.characters.toList(growable: false);
    var shared = 0;
    while (shared < old.length &&
        shared < updated.length &&
        old[shared] == updated[shared]) {
      shared++;
    }
    _previousText = text;
    for (var i = shared; i < old.length; i++) {
      widget.controller.key('backspace');
    }
    _sendText(updated.skip(shared).join());
  }

  void _sendText(String text) {
    var chunk = StringBuffer();
    for (final rune in text.runes) {
      final size = rune > 0xffff ? 2 : 1;
      if (chunk.length + size > 512) {
        widget.controller.text(chunk.toString());
        chunk = StringBuffer();
      }
      chunk.writeCharCode(rune);
    }
    if (chunk.isNotEmpty) widget.controller.text(chunk.toString());
  }

  void _sendKey(String key) {
    // Navigation and editing keys can move the caret outside the tracked text.
    resetInput();
    if (_connected) widget.controller.key(key);
  }

  void resetInput() {
    _previousText = '';
    field.clear();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_connectionChanged);
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Divider(),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: field,
              autofocus: true,
              enabled: _connected,
              textInputAction: TextInputAction.done,
              onEditingComplete: () => _sendKey('enter'),
              decoration: InputDecoration(
                isDense: true,
                border: const OutlineInputBorder(),
                hintText: _connected ? 'Escribe en el PC…' : 'PC desconectado',
              ),
            ),
          ),
          IconButton(
            onPressed: widget.onClose,
            tooltip: 'Cerrar teclado',
            icon: const Icon(Icons.keyboard_hide_outlined),
          ),
        ],
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final (label, key) in [
              ('Enter', 'enter'),
              ('Borrar', 'backspace'),
              ('Tab', 'tab'),
              ('Esc', 'escape'),
              ('←', 'left'),
              ('↑', 'up'),
              ('↓', 'down'),
              ('→', 'right'),
            ])
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _connected ? () => _sendKey(key) : null,
                child: Text(label),
              ),
          ],
        ),
      ),
    ],
  );
}

class _HoldLeftButton extends StatefulWidget {
  const _HoldLeftButton({required this.controller});
  final Controller controller;

  @override
  State<_HoldLeftButton> createState() => _HoldLeftButtonState();
}

class _HoldLeftButtonState extends State<_HoldLeftButton> {
  int? _pointer;
  bool _focused = false;

  void _release(PointerEvent event) {
    if (_pointer != event.pointer) return;
    widget.controller.holdLeft(this, false);
    setState(() => _pointer = null);
  }

  void _click() => widget.controller.button('left');

  @override
  void dispose() {
    widget.controller.holdLeft(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FocusableActionDetector(
      onShowFocusHighlight: (value) => setState(() => _focused = value),
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _click();
            return null;
          },
        ),
      },
      child: Semantics(
        button: true,
        onTap: _click,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) {
            if (_pointer != null || event.buttons & kPrimaryButton == 0) return;
            setState(() => _pointer = event.pointer);
            widget.controller.holdLeft(this, true);
          },
          onPointerUp: _release,
          onPointerCancel: _release,
          child: Container(
            alignment: Alignment.center,
            constraints: const BoxConstraints(minHeight: 48),
            decoration: BoxDecoration(
              color: _pointer != null || _focused
                  ? colors.secondaryContainer
                  : null,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Text(
              'Izquierdo',
              style: TextStyle(
                color: _pointer != null || _focused
                    ? colors.onSecondaryContainer
                    : colors.primary,
              ),
            ),
          ),
        ),
      ),
    );
  }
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
  bool startedWithLeftHeld = false;
  bool canceledGesture = false;
  Offset? lastTap;
  Timer? tapWindow;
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
      canceledGesture = false;
      accumulated = Offset.zero;
      wheel = 0;
      startedWithLeftHeld = widget.controller.leftHeld;
      final previousTap = lastTap;
      _forgetTap();
      if (startedWithLeftHeld) return;
      if (previousTap != null &&
          (previousTap - event.localPosition).distance <= 32) {
        _startDrag();
      } else {
        hold = Timer(const Duration(milliseconds: 380), () {
          if (pointers.length == 1 && travel < 7 && !widget.controller.leftHeld)
            _startDrag();
        });
      }
    } else {
      hold?.cancel();
      _forgetTap();
      sendMovement();
      accumulated = Offset.zero;
      if (dragging) {
        widget.controller.holdLeft(this, false);
        dragging = false;
        canceledGesture = true;
      }
      multi = true;
    }
  }

  void _startDrag() {
    dragging = true;
    widget.controller.holdLeft(this, true);
  }

  void _forgetTap() {
    tapWindow?.cancel();
    lastTap = null;
  }

  void move(PointerMoveEvent event) {
    if (!pointers.contains(event.pointer)) return;
    travel += event.delta.distance;
    if (travel >= 7) hold?.cancel();
    if (multi) {
      if (pointers.length >= 2 && !dragging) wheel += event.delta.dy / 2;
    } else if (travel >= 7 || widget.controller.leftHeld) {
      accumulated += event.delta * 1.35;
    }
    queueMovement();
  }

  void up(PointerEvent event, {bool canceled = false}) {
    if (!pointers.remove(event.pointer)) return;
    canceledGesture |= canceled;
    if (pointers.isNotEmpty) return;
    hold?.cancel();
    flush?.cancel();
    flush = null;
    if (!canceled) sendMovement();
    if (dragging) {
      widget.controller.holdLeft(this, false);
    } else if (!canceledGesture &&
        travel < 7 &&
        !startedWithLeftHeld &&
        !widget.controller.leftHeld) {
      widget.controller.button(multi ? 'right' : 'left');
      if (!multi) {
        lastTap = event.localPosition;
        tapWindow = Timer(kDoubleTapTimeout, _forgetTap);
      }
    }
    dragging = false;
  }

  @override
  void dispose() {
    hold?.cancel();
    flush?.cancel();
    _forgetTap();
    widget.controller.holdLeft(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: down,
      onPointerMove: move,
      onPointerUp: up,
      onPointerCancel: (event) => up(event, canceled: true),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFF151F2D),
          border: Border.all(color: color.outlineVariant),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Semantics(
          label: 'Touchpad',
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                'Dos dedos para desplazar',
                textAlign: TextAlign.center,
                style: TextStyle(color: color.onSurfaceVariant, fontSize: 12),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
