import 'package:flutter/material.dart';

import 'controller.dart';

class PrivateNetworkGuide extends StatefulWidget {
  const PrivateNetworkGuide({super.key, required this.controller, this.pc});

  final Controller controller;
  final Pc? pc;

  @override
  State<PrivateNetworkGuide> createState() => _PrivateNetworkGuideState();
}

class _PrivateNetworkGuideState extends State<PrivateNetworkGuide> {
  final field = TextEditingController();
  late final List<Pc> devices;
  Pc? selected;
  String? error;

  @override
  void initState() {
    super.initState();
    devices = widget.controller.saved.map((link) => link.pc).toList();
    _select(
      devices.where((pc) => pc.identity == widget.pc?.identity).firstOrNull ??
          devices.firstOrNull,
    );
  }

  void _select(Pc? pc) {
    selected = pc;
    field.text = pc == null
        ? ''
        : widget.controller.privateRoute(pc)?.endpoint ?? '';
    error = null;
  }

  void _verify() {
    final pc = selected;
    if (pc == null) return;
    final address = Pc.parseAddress(field.text);
    if (address == null || !PcRoute.isTailscale(address.host)) {
      setState(
        () => error = 'Pega la IPv4 privada del PC y su puerto opcional.',
      );
      return;
    }
    Navigator.pop(context, (pc, address));
  }

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          24,
          0,
          24,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Red privada', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            const Text('Usa el mando desde otra Wi-Fi o desde datos móviles.'),
            const SizedBox(height: 16),
            const Text(
              '1. Instala y conecta Tailscale en Windows y en el celular con la misma cuenta.',
            ),
            const SizedBox(height: 8),
            const Text(
              '2. En PC Controller para Windows, abre Configurar conexión, elige Tailscale y guarda. Copia la dirección privada que muestra el PC.',
            ),
            const SizedBox(height: 8),
            const Text(
              '3. Vincula el PC en una red local y guarda aquí su dirección privada. Luego apaga el Wi-Fi del celular, conéctate de nuevo y comprueba que el mando diga «Red privada».',
            ),
            const SizedBox(height: 16),
            if (selected == null) ...[
              const Text('Primero vincula un PC desde la lista de equipos.'),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Volver a Equipos'),
              ),
            ] else ...[
              if (devices.length > 1) ...[
                DropdownButtonFormField<Pc>(
                  initialValue: selected,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'PC vinculado'),
                  items: [
                    for (final pc in devices)
                      DropdownMenuItem(
                        value: pc,
                        child: Text(pc.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (pc) => setState(() => _select(pc)),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: field,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: 'Dirección privada de ${selected!.name}',
                  hintText: '100.64.1.20:45873',
                  errorText: error,
                ),
                onSubmitted: (_) => _verify(),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _verify,
                child: const Text('Verificar y guardar'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
