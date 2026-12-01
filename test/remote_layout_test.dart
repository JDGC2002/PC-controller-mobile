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
}

void main() {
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

    await tester.tap(find.text('Cerrar'));
    await tester.pumpAndSettle();
    expect(controller.actions, hasLength(start + 2));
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
      await tester.tap(find.text('Más'));
      await tester.pumpAndSettle();
      expect(find.text('Energía'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
