# PC Controller para Android

**Modo monitor.** Autoriza el celular en Windows y pulsa **Ver pantalla**. Android abre una vista horizontal a pantalla completa donde puedes tocar para hacer clic, arrastrar con un dedo, mantener pulsado para hacer clic derecho y deslizar con dos dedos para desplazarte. La barra lateral tiene el teclado y el botón para regresar al mando. Si Android deja la orientación a cargo del dispositivo, gíralo para aprovechar el ancho.

Instala la versión 0.5.0 en ambas apps para tener control táctil directo y mayor fluidez. Al salir o enviar la app al segundo plano se descarta la última imagen y se detiene la captura.

Desde la v0.6.0 Android conserva un identificador aleatorio de la instalación. Conecta una vez a tu agente actualizado de Windows para asociarlo con el vínculo actual. Windows puede reconocer la misma instalación al volver a vincular y mantener el alias que le hayas puesto.

Flutter proporciona la interfaz y los gestos. Kotlin integra el descubrimiento por DNS-SD y los botones físicos de volumen. La app se comunica con [PC Controller para Windows](https://github.com/JDGC2002/pc-controller-desktop) por WebSocket cifrado en la red local.

## Probar

1. Abre el ejecutable de PC Controller en Windows. Conecta el teléfono a la misma red y abre la app.
2. Toca el nombre de tu PC. También puedes elegir **Conectar por dirección IP** e introducir la dirección y el puerto de la ventana de Windows. El puerto predeterminado es `45873`.
3. Comprueba que los códigos coincidan y pulsa **Aceptar** en Windows. Las siguientes conexiones usan el vínculo guardado.
4. En el borde superior del touchpad están **Nueva pestaña**, **Cerrar pestaña**, **Siguiente pestaña** (`Ctrl+Tab`), **Ventanas abiertas** y **Ver pantalla**. **Ventanas abiertas** deja abierto el selector de Windows. Usa el touchpad para elegir una ventana.
5. Debajo del touchpad están los clics, los atajos del navegador y los controles multimedia. **Teclado** envía el texto y las correcciones al PC mientras escribes. El icono del teléfono en esa misma barra activa los botones físicos de volumen del celular para controlar el PC.

Activa **Permitir controles de energía** en Windows. En el mando, abre **Energía**, toca el icono para reiniciar, suspender o apagar y confirma la orden. El encendido por Wake-on-LAN aparece en las opciones del equipo recordado tras una conexión al PC por su dirección Ethernet IPv4. Depende de la tarjeta de red, del firmware y del estado de energía.

## Compartir datos con el PC

Activa **Punto de acceso Wi-Fi** en Android y conecta Windows al Wi-Fi que crea el celular. Abre PC Controller en ambos. En Android toca **Equipos → Compartir datos → Buscar mi PC**. Si no aparece, usa **Conectar por IP** y escribe la **Dirección local** de PC Controller en Windows. El vínculo anterior sirve en esta red.

## Usar el mando desde otra red

En Equipos, abre **Configurar red privada**. La guía explica cómo preparar Tailscale en los dos dispositivos y cómo copiar y verificar la dirección que muestra PC Controller en Windows. El estado **Red privada** bajo el nombre del PC indica qué conexión está usando el mando.

## Compilar

Instala Flutter y el SDK de Android. Desde esta carpeta:

```powershell
flutter pub get
flutter analyze --no-fatal-infos
flutter build apk --debug
```

El APK de prueba queda en `build/app/outputs/flutter-apk/app-debug.apk`. Puedes usar `flutter run` con un emulador o un teléfono con depuración USB. Para conectar un emulador al PC anfitrión puedes probar `10.0.2.2` con el puerto de Windows.

## Publicar y actualizar

Incrementa la versión y el código numérico en `pubspec.yaml`. Configura `PC_CONTROLLER_ANDROID_KEYSTORE` con la ruta del almacén PKCS#12 de PC Controller y `PC_CONTROLLER_ANDROID_PASSWORD` con su contraseña en el entorno del proceso. El alias es `pc-controller`. Ejecuta `flutter build apk --release` y comprueba la firma de `build/app/outputs/flutter-apk/app-release.apk` con `apksigner verify --print-certs` antes de distribuirlo.

Conserva una copia privada del almacén y la contraseña en un gestor de secretos. Android usa esa firma para aceptar futuras actualizaciones sobre la app instalada. En el PC de desarrollo el almacén está en `%LOCALAPPDATA%\PCControllerSigning\android-release.p12` y la contraseña está protegida con DPAPI para la cuenta de Windows actual. La copia protegida con DPAPI depende de esa cuenta, así que guarda la contraseña por separado para poder restaurarla en otro equipo.

Android consulta la última versión publicada al abrir la app o volver a ella. También puedes comprobarla en **Equipos → Buscar actualizaciones**. La primera instalación sobre un APK anterior de prueba requiere desinstalar ese APK y volver a vincular el equipo. Las actualizaciones siguientes con la firma de producción se instalan sobre la app existente.
