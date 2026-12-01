import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_controller/controller.dart';
import 'package:pc_controller/main.dart';

class _RemoteController extends Controller {
  final actions = <String>[];

  @override
  void shortcut(String action) => actions.add(action);

  @override
  void media(String action) => actions.add(action);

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
    expect(find.text('Ver pantalla'), findsNothing);

    controller.screenPreview.configure(
      Uri.parse('wss://10.0.2.2:45873/control'),
      'test-pin',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Remote(controller: controller)),
      ),
    );
    await tester.tap(find.text('Ver pantalla'));
    await tester.pump();
    expect(find.text('Cargando pantalla…'), findsOneWidget);
    expect(find.byType(TouchSurface).hitTestable(), findsOneWidget);
    controller.screenPreview.deny(1, 'Autoriza la vista en Windows.');
    await tester.pump();
    expect(find.text('Autoriza la vista en Windows.'), findsOneWidget);
    expect(find.text('Cargando pantalla…'), findsNothing);
    await tester.tap(find.text('Ver pantalla'));
    await tester.pump();
    await tester.tap(find.text('Ocultar pantalla'));
    await tester.pump();
    expect(controller.screenPreview.image, isNull);
    expect(find.byTooltip('Reproducir o pausar').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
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
      final controller = _RemoteController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Remote(controller: controller)),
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
      expect(controller.actions, ['browserBack', 'playPause']);
      expect(find.text('Teclado').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Más'));
      await tester.pumpAndSettle();
      expect(find.text('Energía'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
