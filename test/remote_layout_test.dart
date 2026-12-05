import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_controller/controller.dart';
import 'package:pc_controller/main.dart';
import 'package:pc_controller/monitor_view.dart';

class _RemoteController extends Controller {
  final actions = <String>[];
  final pointerActions = <String>[];

  @override
  void button(String button, [String phase = 'click']) =>
      pointerActions.add('$button:$phase');

  @override
  void move(int dx, int dy) => pointerActions.add('move:$dx,$dy');

  @override
  void shortcut(String action) => actions.add(action);

  @override
  void media(String action) => actions.add(action);

  @override
  void preparePower(String action) {
    actions.add('prepare:$action');
    powerAction = action;
    powerNonce = 'test-nonce';
    notifyListeners();
  }

  @override
  void finishPower({required bool confirmed}) {
    if (powerNonce == null) return;
    actions.add(confirmed ? 'confirm:$powerAction' : 'cancel:$powerAction');
    powerAction = powerNonce = null;
    notifyListeners();
  }

  @override
  void text(String value) => actions.add('text:$value');

  @override
  void key(String key) => actions.add('key:$key');

  @override
  void togglePreview() {
    if (screenPreview.active) {
      screenPreview.stop();
    } else {
      screenPreview.begin();
    }
  }
}

void main() {
  testWidgets(
    'el segundo toque arrastra y el clic izquierdo admite otro dedo',
    (tester) async {
      final controller = _RemoteController()..connected = true;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Remote(controller: controller)),
        ),
      );
      final position = tester.getCenter(find.byType(TouchSurface));
      await tester.tapAt(position);
      final second = await tester.startGesture(position);
      await second.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 20));
      await second.up();
      expect(controller.pointerActions, [
        'left:click',
        'left:down',
        'move:27,0',
        'left:up',
      ]);

      controller.pointerActions.clear();
      final hold = await tester.startGesture(
        tester.getCenter(find.text('Izquierdo')),
      );
      final pad = await tester.startGesture(position);
      await pad.moveBy(const Offset(4, 0));
      await pad.up();
      expect(controller.pointerActions, ['left:down', 'move:5,0']);
      expect(controller.leftHeld, isTrue);
      await hold.cancel();
      expect(controller.pointerActions.last, 'left:up');
      expect(controller.leftHeld, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'el monitor mide la vista, cambia de pantalla y conserva el menú de volumen',
    (tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(1360, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final controller = _RemoteController()..connected = true;
      addTearDown(controller.dispose);
      final preview = controller.screenPreview;
      preview.configure(
        Uri.parse('wss://10.0.2.2/control'),
        'test-pin',
        monitor: true,
        adaptive: true,
        region: true,
        adapt: true,
        adaptAcrossMonitors: true,
        thumbnails: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Remote(controller: controller)),
        ),
      );
      await tester.tap(find.byTooltip('Ver pantalla'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 200));
      expect(preview.viewport, (1024, 640));
      final monitorSession = preview.monitorSession;
      expect(monitorSession, matches(RegExp(r'^[a-f0-9]{32}$')));
      final firstRequest = preview.requestId;
      const displays = [
        {'id': '1', 'index': 1, 'primary': true, 'width': 1920, 'height': 1080},
        {
          'id': '2',
          'index': 2,
          'primary': false,
          'width': 1080,
          'height': 1920,
        },
      ];
      preview.acceptDisplays(firstRequest, '1', displays, blocked: false);
      preview.updateDisplayAdaptation({
        'id': firstRequest,
        'status': 'kept',
        'operation': 'temporary-display-mode',
      });
      await tester.pumpAndSettle();
      expect(find.byTooltip('Monitor 1 · Principal'), findsOneWidget);
      final top = find.byTooltip('Ocultar miniaturas');
      await tester.drag(top, const Offset(0, -48));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Monitor 2'), findsNothing);
      await tester.drag(
        find.byTooltip('Mostrar miniaturas'),
        const Offset(0, 48),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Monitor 2'));
      await tester.pumpAndSettle();
      expect(preview.requestId, greaterThan(firstRequest));
      preview.acceptDisplays(preview.requestId, '2', displays, blocked: false);
      preview.acceptDisplays(firstRequest, '1', displays, blocked: false);
      expect(preview.selectedDisplay, '2');
      expect(preview.monitorSession, monitorSession);
      expect(preview.displayAdaptation?['operation'], 'temporary-display-mode');
      expect(find.byTooltip('Restaurar resolución del PC'), findsOneWidget);
      preview.acceptThumbnail(firstRequest, '1', '/9j/2Q==');
      expect(preview.thumbnail('1'), isNull);
      final music = const [
        'Pista anterior',
        'Reproducir o pausar',
        'Pista siguiente',
      ];
      expect(
        music
            .map((label) => tester.getCenter(find.byTooltip(label)).dy)
            .toSet(),
        hasLength(1),
      );
      await tester.drag(
        find.byTooltip('Ocultar accesos rápidos'),
        const Offset(60, 0),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Pista anterior'), findsNothing);
      await tester.drag(
        find.byTooltip('Mostrar accesos rápidos'),
        const Offset(-60, 0),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Pista anterior'), findsOneWidget);

      await tester.tap(find.byTooltip('Volumen y reproducción'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Subir volumen'));
      await tester.pump();
      await tester.tap(find.text('Subir volumen'));
      await tester.pump();
      expect(controller.actions, ['volumeUp', 'volumeUp']);
      await tester.pumpWidget(const SizedBox());
      expect(preview.monitorSession, isNull);
    },
  );

  testWidgets('iOS controla el volumen desde los botones del mando', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final controller = _RemoteController()..connected = true;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Remote(controller: controller)),
      ),
    );
    expect(find.byTooltip('Activar botones físicos de volumen'), findsNothing);
    await tester.tap(find.byTooltip('Subir volumen'));
    expect(controller.actions, ['volumeUp']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('la vista se solicita y puede fallar sin cerrar el mando', (
    tester,
  ) async {
    final controller = _RemoteController()..connected = true;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Remote(controller: controller)),
      ),
    );
    expect(find.byTooltip('Ver pantalla'), findsNothing);

    controller.screenPreview.configure(
      Uri.parse('wss://10.0.2.2:45873/control'),
      'test-pin',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Remote(controller: controller)),
      ),
    );
    await tester.tap(find.byTooltip('Ver pantalla'));
    await tester.pumpAndSettle();
    expect(find.text('Conectando con el monitor…'), findsOneWidget);
    expect(find.byType(MonitorView), findsOneWidget);
    expect(find.byType(TouchSurface).hitTestable(), findsNothing);
    controller.screenPreview.deny(1, 'Autoriza la vista en Windows.');
    await tester.pump();
    expect(find.text('Autoriza la vista en Windows.'), findsOneWidget);
    expect(find.text('Conectando con el monitor…'), findsNothing);
    await tester.tap(find.text('Reintentar'));
    await tester.pump();
    await tester.tap(find.byTooltip('Salir del modo monitor'));
    await tester.pumpAndSettle();
    expect(controller.screenPreview.image, isNull);
    expect(controller.screenPreview.active, isFalse);
    expect(find.byTooltip('Reproducir o pausar').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('solicita horizontal y restaura la orientación al salir', (
    tester,
  ) async {
    final controller = _RemoteController()..connected = true;
    addTearDown(controller.dispose);
    final orientations = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          orientations.add(call.arguments);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Remote(controller: controller)),
      ),
    );
    controller.screenPreview.configure(
      Uri.parse('wss://10.0.2.2/control'),
      'test-pin',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Remote(controller: controller)),
      ),
    );
    await tester.tap(find.byTooltip('Ver pantalla'));
    await tester.pumpAndSettle();
    expect(orientations.first, [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ]);
    await tester.tap(find.byTooltip('Salir del modo monitor'));
    await tester.pumpAndSettle();
    expect(orientations.last, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(320, 600), const Size(680, 320)]) {
    testWidgets('el monitor conserva los atajos en $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = _RemoteController()..connected = true;
      addTearDown(controller.dispose);
      controller.screenPreview.configure(
        Uri.parse('wss://10.0.2.2/control'),
        'test-pin',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Remote(controller: controller)),
        ),
      );
      await tester.tap(find.byTooltip('Ver pantalla'));
      await tester.pumpAndSettle();
      for (final label in [
        'Nueva pestaña',
        'Cerrar pestaña',
        'Siguiente pestaña',
        'Ventanas abiertas',
        'Atrás',
        'Adelante',
        'Recargar',
      ]) {
        final button = find.byTooltip(label).hitTestable();
        expect(button, findsOneWidget);
        expect(tester.getSize(button), const Size(48, 48));
        await tester.tap(button);
      }
      expect(controller.actions, [
        'newTab',
        'closeTab',
        'nextTab',
        'switchApp',
        'browserBack',
        'browserForward',
        'browserReload',
      ]);

      final start = controller.actions.length;
      await tester.tap(find.byTooltip('Teclado del monitor'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'uno');
      await tester.tap(find.byTooltip('Ventanas abiertas'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'dos');
      expect(controller.actions.skip(start), [
        'text:uno',
        'switchApp',
        'text:dos',
      ]);
      await tester.tap(find.byTooltip('Salir del modo monitor'));
      await tester.pumpAndSettle();
      expect(find.byType(MonitorView), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('el toque directo, el arrastre y el scroll respetan la imagen', (
    tester,
  ) async {
    final actions = <(String, int, int, int?)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 200,
              child: MonitorSurface(
                enabled: true,
                send: (phase, x, y, {delta}) =>
                    actions.add((phase, x, y, delta)),
                onTouch: () {},
                child: const ColoredBox(color: Colors.black),
              ),
            ),
          ),
        ),
      ),
    );
    final surface = find.byType(MonitorSurface);
    final center = tester.getCenter(surface);
    await tester.tapAt(center);
    expect(actions.single, ('click', 32768, 32768, null));
    await tester.tapAt(center + const Offset(210, 0));
    expect(actions, hasLength(1));
    final hold = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 270));
    expect(actions.last.$1, 'down');
    await hold.moveBy(const Offset(50, 0));
    await tester.pump(const Duration(milliseconds: 17));
    await hold.up();
    expect(actions.skip(1).map((action) => action.$1), ['down', 'move', 'up']);

    final twoFingerStart = await tester.startGesture(center);
    final twoFingerEnd = await tester.startGesture(
      center + const Offset(30, 0),
    );
    await twoFingerStart.up();
    await twoFingerEnd.up();
    expect(actions.last.$1, 'right');

    final drag = await tester.startGesture(center);
    await drag.moveBy(const Offset(55, 0));
    await tester.pump(const Duration(milliseconds: 17));
    await drag.moveBy(const Offset(400, 0));
    await drag.up();
    expect(actions.skip(5).map((action) => action.$1), ['down', 'move', 'up']);
    expect(actions.last.$2, 65535);

    final first = await tester.startGesture(center);
    final second = await tester.startGesture(center + const Offset(40, 0));
    await first.moveBy(const Offset(0, -60));
    await second.moveBy(const Offset(0, -60));
    await first.up();
    await second.up();
    expect(actions.skip(8).map((action) => action.$1), ['scroll', 'scroll']);
    expect(actions.last.$4, -120);
  });

  testWidgets('el pellizco amplía sin enviar clics ni scroll al PC', (
    tester,
  ) async {
    final actions = <String>[];
    final zoom = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 200,
              child: MonitorSurface(
                enabled: true,
                onTouch: () {},
                onZoom: (factor, _) => zoom.add(factor),
                send: (phase, x, y, {delta}) => actions.add(phase),
                child: const ColoredBox(color: Colors.black),
              ),
            ),
          ),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(MonitorSurface));
    final left = await tester.startGesture(center - const Offset(25, 0));
    final right = await tester.startGesture(center + const Offset(25, 0));
    await left.moveBy(const Offset(-30, 0));
    await right.moveBy(const Offset(30, 0));
    await left.up();
    await right.up();
    expect(actions, isEmpty);
    expect(
      zoom.fold(1.0, (scale, factor) => scale * factor),
      closeTo(2.2, .01),
    );

    final a = await tester.startGesture(center - const Offset(25, 0));
    final b = await tester.startGesture(center + const Offset(25, 0));
    await a.moveBy(const Offset(0, -60));
    await b.moveBy(const Offset(0, -60));
    await a.up();
    await b.up();
    expect(actions, isNotEmpty);
    expect(actions, everyElement('scroll'));
  });

  testWidgets('el teclado envía cambios y correcciones en vivo', (
    tester,
  ) async {
    final controller = _RemoteController()..connected = true;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Remote(controller: controller)),
      ),
    );
    await tester.tap(find.text('Teclado'));
    await tester.pumpAndSettle();

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'cafe',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 0, end: 4),
      ),
    );
    expect(controller.actions, ['text:cafe']);
    await tester.enterText(find.byType(TextField), 'café');
    expect(controller.actions, ['text:cafe', 'key:backspace', 'text:é']);
    await tester.enterText(find.byType(TextField), 'caf');
    expect(controller.actions.last, 'key:backspace');
    await tester.tap(find.text('Enter'));
    expect(controller.actions.last, 'key:enter');
    expect(find.text('caf'), findsNothing);

    final pasted = List.filled(300, '🙂').join();
    final start = controller.actions.length;
    await tester.enterText(find.byType(TextField), pasted);
    final parts = controller.actions
        .skip(start)
        .map((e) => e.substring(5))
        .toList();
    expect(parts, hasLength(2));
    expect(parts.every((part) => part.length <= 512), isTrue);
    expect(parts.join(), pasted);

    expect(find.byType(TouchSurface).hitTestable(), findsOneWidget);
    await tester.tap(find.byType(TouchSurface));
    await tester.enterText(find.byType(TextField), 'otro');
    expect(controller.actions.last, 'text:otro');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(controller.actions.last, 'key:enter');
    await tester.tap(find.byTooltip('Cerrar teclado'));
    await tester.pumpAndSettle();
    expect(controller.actions, hasLength(start + 4));
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(320, 600), const Size(680, 320)]) {
    testWidgets('mando y accesos comparten pantalla en $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = _RemoteController()..connected = true;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (_, _) => Remote(controller: controller),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(TouchSurface).hitTestable(), findsOneWidget);
      expect(find.byTooltip('Atrás').hitTestable(), findsOneWidget);
      expect(
        find.byTooltip('Reproducir o pausar').hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Atrás'));
      await tester.tap(find.byTooltip('Reproducir o pausar'));
      for (final label in [
        'Nueva pestaña',
        'Cerrar pestaña',
        'Siguiente pestaña',
        'Ventanas abiertas',
      ]) {
        final button = find.byTooltip(label);
        expect(button.hitTestable(), findsOneWidget);
        final touchpad = tester.getRect(find.byType(TouchSurface));
        expect(touchpad.contains(tester.getCenter(button)), isTrue);
        expect(tester.getCenter(button).dy, lessThan(touchpad.top + 48));
        await tester.tap(button);
      }
      expect(controller.actions, [
        'browserBack',
        'playPause',
        'newTab',
        'closeTab',
        'nextTab',
        'switchApp',
      ]);
      final keyboard = find
          .widgetWithText(FilledButton, 'Teclado')
          .hitTestable();
      expect(keyboard, findsOneWidget);
      final keyboardBounds = tester.getRect(keyboard);
      final powerBounds = tester.getRect(find.byTooltip('Energía'));
      expect(
        keyboardBounds.width / (powerBounds.right - keyboardBounds.left),
        closeTo(.5, .05),
      );
      expect(
        tester.getCenter(find.byTooltip('Portapapeles')).dx,
        greaterThan(keyboardBounds.right),
      );
      await tester.tap(find.byTooltip('Activar botones físicos de volumen'));
      await tester.pump();
      expect(controller.volumeButtons, isTrue);
      await tester.tap(find.byTooltip('Desactivar botones físicos de volumen'));
      await tester.pump();
      expect(controller.volumeButtons, isFalse);
      await tester.tap(find.byTooltip('Energía'));
      await tester.pumpAndSettle();
      for (final label in ['Reiniciar', 'Suspender', 'Apagar']) {
        expect(find.byTooltip(label).hitTestable(), findsOneWidget);
        expect(find.text(label), findsNothing);
      }
      expect(find.byTooltip('Diapositiva anterior'), findsNothing);
      expect(find.text('Diapositiva siguiente'), findsNothing);

      await tester.tap(find.byTooltip('Apagar'));
      await tester.pumpAndSettle();
      expect(controller.actions.last, 'prepare:shutdown');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(controller.actions.last, 'cancel:shutdown');

      await tester.tap(find.byTooltip('Energía'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Reiniciar'));
      await tester.pumpAndSettle();
      expect(controller.actions.last, 'prepare:restart');
      await tester.tap(find.text('Confirmar'));
      await tester.pumpAndSettle();
      expect(controller.actions.last, 'confirm:restart');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
