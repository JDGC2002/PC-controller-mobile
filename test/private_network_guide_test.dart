import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_controller/controller.dart';
import 'package:pc_controller/private_network_guide.dart';

void main() {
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
