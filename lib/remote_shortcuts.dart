import 'package:material_ui/material_ui.dart';

enum NavigationShortcut {
  back('Atrás', Icons.arrow_back, 'browserBack'),
  forward('Adelante', Icons.arrow_forward, 'browserForward'),
  reload('Recargar', Icons.refresh, 'browserReload'),
  newTab('Nueva pestaña', Icons.add, 'newTab'),
  closeTab('Cerrar pestaña', Icons.close, 'closeTab'),
  nextTab('Siguiente pestaña', Icons.tab, 'nextTab'),
  windows('Ventanas abiertas', Icons.layers_outlined, 'switchApp');

  const NavigationShortcut(this.label, this.icon, this.command);

  final String label;
  final IconData icon;
  final String command;

  static const browser = [back, forward, reload];
  static const tabsAndWindows = [newTab, closeTab, nextTab, windows];

  IconButton button(VoidCallback? onPressed) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    icon: Icon(icon, size: 21),
  );
}

enum MediaShortcut {
  previous('Pista anterior', Icons.skip_previous, 'previous'),
  playPause('Reproducir o pausar', Icons.play_circle_outline, 'playPause'),
  next('Pista siguiente', Icons.skip_next, 'next'),
  mute('Silenciar', Icons.volume_off_outlined, 'mute'),
  volumeDown('Bajar volumen', Icons.remove, 'volumeDown'),
  volumeUp('Subir volumen', Icons.add, 'volumeUp');

  const MediaShortcut(this.label, this.icon, this.command);

  final String label;
  final IconData icon;
  final String command;
}
