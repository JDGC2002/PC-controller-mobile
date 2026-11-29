# PC Controller para Android

Flutter proporciona la interfaz y los gestos. Kotlin integra el descubrimiento por DNS-SD y los botones físicos de volumen. La app se comunica con [PC Controller para Windows](https://github.com/JDGC2002/pc-controller-desktop) por WebSocket cifrado en la red local.

## Probar

1. Abre el ejecutable de PC Controller en Windows. Conecta el teléfono a la misma red y abre la app.
2. Toca el nombre de tu PC. También puedes elegir **Conectar por dirección IP** e introducir la dirección y el puerto de la ventana de Windows. El puerto predeterminado es `45873`.
3. Comprueba que los códigos coincidan y pulsa **Aceptar** en Windows. Las siguientes conexiones usan el vínculo guardado.
4. En **Multimedia**, activa los botones físicos si quieres ajustar el volumen del PC desde el teléfono. En **Más** están los atajos, el portapapeles de texto y la energía.

Antes de usar energía, activa **Permitir apagar, reiniciar y suspender desde el móvil** en Windows. La app pide confirmación antes de enviar la orden. El encendido por Wake-on-LAN aparece en las opciones del equipo recordado tras una conexión al PC por su dirección Ethernet IPv4. Depende de la tarjeta de red, del firmware y del estado de energía.

## Compilar

Instala Flutter y el SDK de Android. Desde esta carpeta:

```powershell
flutter pub get
flutter analyze --no-fatal-infos
flutter build apk --debug
```

El APK de prueba queda en `build/app/outputs/flutter-apk/app-debug.apk`. Puedes usar `flutter run` con un emulador o un teléfono con depuración USB. Para conectar un emulador al PC anfitrión puedes probar `10.0.2.2` con el puerto de Windows.
