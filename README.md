# PC Controller para Android y iOS

**Modo monitor.** Autoriza el celular en Windows y pulsa **Ver pantalla**. La app ajusta la resolución de la imagen al espacio disponible y a la velocidad de la conexión. Puedes tocar para hacer clic, arrastrar con un dedo, mantener pulsado para hacer clic derecho y deslizar con dos dedos para desplazarte. La barra lateral reúne el teclado, los atajos y **Volumen y reproducción**. Si el sistema deja la orientación a cargo del dispositivo, gíralo para aprovechar el ancho.

Para cambiar de pantalla, marca **Permitir también otros monitores** para ese celular en Windows. Toca una miniatura encima de la imagen para abrir ese monitor. Si acabas de conectar una pantalla o de conceder el permiso, abre **Elegir monitor** y toca **Actualizar monitores**.

Mantén un dedo sobre un icono o una ventana y deslízalo para arrastrar. Levántalo para soltar. Da un toque breve con dos dedos para hacer clic derecho y desliza dos dedos para desplazarte.

En el modo monitor tienes **Pista anterior**, **Reproducir o pausar** y **Pista siguiente**. Abre **Volumen y reproducción → Escuchar sonido del PC** para recibir el audio de Windows en el celular. La transmisión se corta al salir del monitor. El sonido también sigue saliendo por el dispositivo de audio del PC.

Desliza el tirador de arriba hacia arriba o abajo para ocultar o mostrar las miniaturas. En horizontal, arrastra el tirador lateral hacia la derecha para ocultar los accesos rápidos y hacia la izquierda para abrirlos. También puedes tocar ambos tiradores.

**Adaptar pantalla del PC** aplica un modo temporal a los monitores autorizados y compatibles. El ajuste sigue activo al cambiar de monitor mientras mantienes abierta la vista. Pulsa el botón de contraer o vuelve al touchpad para restaurar las resoluciones originales.

Al salir del monitor o enviar la app al segundo plano se descarta la última imagen y se detiene la captura.

Desde la v0.6.0 Android conserva un identificador aleatorio de la instalación. Conecta una vez a tu agente actualizado de Windows para asociarlo con el vínculo actual. Windows puede reconocer la misma instalación al volver a vincular y mantener el alias que le hayas puesto.

Android y iOS comparten la interfaz, los gestos, la vinculación y la conexión cifrada con [PC Controller para Windows](https://github.com/JDGC2002/pc-controller-desktop). Kotlin integra el descubrimiento y los botones físicos de volumen en Android. Swift integra Bonjour en iOS. Acepta el permiso **Red local** en iOS para encontrar tu PC.

## Probar

1. Abre el ejecutable de PC Controller en Windows. Conecta el teléfono a la misma red y abre la app.
2. Toca el nombre de tu PC. También puedes elegir **Conectar por dirección IP** e introducir la dirección y el puerto de la ventana de Windows. El puerto predeterminado es `45873`.
3. Comprueba que los códigos coincidan y pulsa **Aceptar** en Windows. Las siguientes conexiones usan el vínculo guardado.
4. En el borde superior del touchpad están **Nueva pestaña**, **Cerrar pestaña**, **Siguiente pestaña** (`Ctrl+Tab`), **Ventanas abiertas** y **Ver pantalla**. **Ventanas abiertas** deja abierto el selector de Windows. Usa el touchpad para elegir una ventana.
5. Debajo del touchpad están los clics, los atajos del navegador y los controles multimedia. **Teclado** envía el texto y las correcciones al PC mientras escribes. En Android, el icono del altavoz junto a **Teclado** activa los botones físicos de volumen del celular para controlar el PC.
6. Para seleccionar texto o arrastrar, toca dos veces el touchpad y desliza sin levantar el dedo en el segundo toque. También puedes mantener **Izquierdo** con un dedo y mover el touchpad con otro.

Activa **Permitir controles de energía** en Windows. En el mando, pulsa el icono de rayo **Energía**, elige reiniciar, suspender o apagar y confirma la orden. En Android, el encendido por Wake-on-LAN aparece en las opciones del equipo recordado tras una conexión al PC por su dirección Ethernet IPv4. Depende de la tarjeta de red, del firmware y del estado de energía.

## Copiar imágenes entre Android y Windows

1. Actualiza ambos dispositivos a la v0.8.0 y conecta el mando con Windows desbloqueado.
2. Copia una imagen desde una app que permita copiarla. En el mando, abre **Portapapeles** y toca **Enviar imagen al PC** o **Copiar imagen del PC**.
3. En el dispositivo de destino, pega la imagen en una app compatible. El tamaño máximo de transferencia es 16 MB y 12 megapíxeles.

## Compartir datos con el PC

Activa **Punto de acceso Wi-Fi** en Android o **Compartir Internet** en el iPhone. Conecta Windows a ese Wi-Fi. Abre PC Controller en ambos y toca **Equipos → Compartir datos → Buscar mi PC**. Si no aparece, usa **Conectar por IP** y escribe la **Dirección local** de PC Controller en Windows. El vínculo anterior sirve en esta red.

## Usar el mando desde otra red

En Equipos, abre **Configurar red privada**. La guía explica cómo preparar Tailscale en los dos dispositivos y cómo copiar y verificar la dirección que muestra PC Controller en Windows. El estado **Red privada** bajo el nombre del PC indica qué conexión está usando el mando.

## Compilar

Instala Flutter y el SDK de Android. Desde esta carpeta:

```powershell
flutter pub get
flutter analyze --no-fatal-infos
flutter build apk --flavor direct --debug
```

El APK de prueba queda en `build/app/outputs/flutter-apk/app-direct-debug.apk`. Usa `flutter run --flavor direct` con un emulador o un teléfono Android con depuración USB. Para conectar un emulador Android al PC anfitrión puedes probar `10.0.2.2` con el puerto de Windows. Para iOS, ejecuta `flutter run` en macOS con Xcode y un iPhone conectado.

## Publicar y actualizar

Consulta la [guía de Google Play y App Store](PUBLICACION.md). Para el APK de la web, incrementa la versión y el código numérico en `pubspec.yaml`. Configura `PC_CONTROLLER_ANDROID_KEYSTORE` con la ruta del almacén PKCS#12 de PC Controller y `PC_CONTROLLER_ANDROID_PASSWORD` con su contraseña en el entorno del proceso. El alias es `pc-controller`. Ejecuta `flutter build apk --flavor direct --release` y comprueba la firma de `build/app/outputs/flutter-apk/app-direct-release.apk` con `apksigner verify --print-certs` antes de distribuirlo.

Conserva una copia privada del almacén y la contraseña en un gestor de secretos. Android usa esa firma para aceptar futuras actualizaciones sobre la app instalada. En el PC de desarrollo el almacén está en `%LOCALAPPDATA%\PCControllerSigning\android-release.p12` y la contraseña está protegida con DPAPI para la cuenta de Windows actual. La copia protegida con DPAPI depende de esa cuenta, así que guarda la contraseña por separado para poder restaurarla en otro equipo.

El APK de la web consulta la última versión publicada al abrir la app o volver a ella. También puedes comprobarla en **Equipos → Buscar actualizaciones**. La primera instalación sobre un APK anterior de prueba requiere desinstalar ese APK y volver a vincular el equipo. Las actualizaciones siguientes con la firma de producción se instalan sobre la app existente. Google Play y App Store gestionan las actualizaciones de sus versiones.
