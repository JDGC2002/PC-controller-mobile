import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_controller/controller.dart';
import 'package:pc_controller/main.dart';
import 'package:pc_controller/private_network_guide.dart';

void main() {
  testWidgets(
    'Compartir datos permite buscar el PC y abrir la conexión por IP',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 600);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final messenger = tester.binding.defaultBinaryMessenger;
      const platform = MethodChannel('pc_controller/platform');
      var discoveries = 0;
      messenger.setMockMethodCallHandler(platform, (call) async {
        if (call.method == 'discover') discoveries++;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
      await tester.pumpWidget(const PcControllerApp());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Compartir datos'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Punto de acceso Wi-Fi'), findsOneWidget);
      expect(find.textContaining('Dirección local'), findsOneWidget);
      await tester.tap(find.text('Buscar mi PC'));
      await tester.pumpAndSettle();
      expect(find.text('Compartir datos con el PC'), findsNothing);
      expect(discoveries, 2);

      await tester.tap(find.text('Compartir datos'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Conectar por IP'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(TextField, 'Dirección del PC'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('iOS explica cómo compartir Internet y ofrece la política', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(const PcControllerApp());
    await tester.pumpAndSettle();

    expect(find.text('Buscar actualizaciones'), findsNothing);
    await tester.tap(find.text('Compartir datos'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Permitir a otros conectarse'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      await tester.tap(find.text('Privacidad'));
      await DefaultAssetBundle.of(tester.element(find.byType(Home)))
          .loadString('assets/privacidad.txt');
    });
    await tester.pumpAndSettle();
    expect(find.text('Política de privacidad'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('explica cómo vincular sin pedir una IP antes de tiempo', (
    tester,
  ) async {
    final controller = Controller();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PrivateNetworkGuide(controller: controller)),
      ),
    );
    expect(find.textContaining('Instala y conecta Tailscale'), findsOneWidget);
    expect(find.text('Volver a Equipos'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('elige el PC, precarga la ruta y valida la dirección privada', (
    tester,
  ) async {
    final controller = Controller();
    addTearDown(controller.dispose);
    controller.saved.add(
      const LinkRecord('Mi PC', 'pin', 'token', [
        PcRoute(RouteType.lan, '192.168.1.20', 45873),
        PcRoute(RouteType.vpn, '100.90.2.3', 45999),
      ]),
    );
    (Pc, Pc)? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selected = await showModalBottomSheet<(Pc, Pc)>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => PrivateNetworkGuide(controller: controller),
                );
              },
              child: const Text('Guía'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Guía'));
    await tester.pumpAndSettle();
    expect(find.text('100.90.2.3:45999'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '192.168.1.20');
    await tester.tap(find.text('Verificar y guardar'));
    await tester.pump();
    expect(find.textContaining('Pega la IPv4 privada'), findsOneWidget);
    expect(selected, isNull);
    await tester.enterText(find.byType(TextField), '100.101.4.8:45876');
    await tester.tap(find.text('Verificar y guardar'));
    await tester.pumpAndSettle();
    expect(selected?.$1.name, 'Mi PC');
    expect(selected?.$2.endpoint, '100.101.4.8:45876');
  });
}
