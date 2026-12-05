# Publicar PC Controller en Google Play y App Store

Android y iOS comparten la interfaz, la vinculación, la conexión cifrada y los controles en `lib/`. Kotlin integra Android y Swift integra Bonjour y los cambios de red en iOS. Para la 0.10.0, verifica el número de compilación de `pubspec.yaml` contra los canales que ya hayas usado. El agente publicado se distribuye desde la [web de PC Controller](https://pc-controller.jhondgomez.com/).

## Estado de preparación

| Entrega | Preparado | Falta verificar |
|---|---|---|
| Google Play | Variantes `play` y `direct`, identificador estable y firma de los APK públicos. | AAB de producción del hito, firma en consola, manifiesto final sin permiso para instalar APK, pruebas cerradas si aplican y aprobación de la tienda. |
| iPhone → Windows | Proyecto iOS, Bonjour, permiso de red local y perfil de almacenamiento Keychain. La interfaz del monitor se comparte con Android. | Archivo firmado con Xcode 26 o posterior, prueba con iPhone físico, revisión de la declaración de cifrado, manifiestos de privacidad y TestFlight. |
| Android o iPhone → Mac | El protocolo permite negociar capacidades por equipo. | Agente de macOS, permisos de Accesibilidad y grabación de pantalla, captura Retina, pruebas y firma. Para la web, usa Developer ID y notarización. Si distribuyes por Mac App Store, verifica los requisitos de ese canal. |

Compara los datos del binario final con la política pública y las declaraciones de App Privacy y Seguridad de los datos. Revisa comandos y texto, emparejamiento, permisos de captura y revocación, imágenes temporales en el portapapeles Android, y peticiones del actualizador web. Los flujos de captura y portapapeles son manuales y usan la conexión del equipo vinculado. La publicidad requerirá actualizar las declaraciones según el SDK y los datos que recopile. [App Privacy](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy/) · [Seguridad de los datos](https://support.google.com/googleplay/android-developer/answer/10787469)

## Google Play

1. Abre una cuenta en Play Console y completa la verificación que pida Google. La inscripción tiene un pago único de **US$25**. Crea **PC Controller** como app gratuita. [Registro de Play Console](https://support.google.com/googleplay/android-developer/answer/6112435?hl=es)
2. Conserva el identificador `net.pccontroller.pc_controller`. En **Play App Signing**, elige importar la **clave de firma del APK ya publicado** con el procedimiento PEPK que indique Console. Eso mantiene la firma que permite actualizar sobre el APK de la web. Si eliges una clave de subida distinta, firma el AAB con la clave de subida registrada y sigue firmando el APK de la web con la clave original. [Configurar Play App Signing](https://support.google.com/googleplay/android-developer/answer/9842756?hl=es)
3. Genera el AAB desde `apps/mobile`. El SDK actual compila para Android 16 (API 36). La variante `play` recibe actualizaciones de Google Play. La variante `direct` conserva el actualizador por APK para la web. [Nivel de API exigido](https://support.google.com/googleplay/android-developer/answer/11926878?hl=es) · [Política de instalación de paquetes](https://support.google.com/googleplay/android-developer/answer/12085295?hl=es)

   ```powershell
   flutter pub get
   flutter build appbundle --flavor play --release
   ```

   Para firmar, el proceso necesita `PC_CONTROLLER_ANDROID_KEYSTORE` con la ruta del PKCS#12 y `PC_CONTROLLER_ANDROID_PASSWORD` con su clave. El alias predeterminado es `pc-controller`. Usa `PC_CONTROLLER_ANDROID_KEY_ALIAS` si tu clave de subida tiene otro alias. El AAB se genera en `build/app/outputs/bundle/playRelease/app-play-release.aab`.

4. Completa **Ficha de Play Store** y **Contenido de la app**. Sube icono, capturas reales, descripción y correo de soporte. Usa la [política de privacidad pública](https://pc-controller.jhondgomez.com/privacidad) en la ficha. La app muestra la política en **Equipos → Privacidad**. Completa **Seguridad de los datos**, clasificación de contenido y acceso para revisión según la compilación que vas a subir. [Requisitos de Play Console](https://support.google.com/googleplay/android-developer/answer/10788890?hl=es)
5. Sube el AAB a **Prueba interna**. Valida vinculación, mando, zoom, selector de monitores y restauración al volver al touchpad. Prueba la actualización sobre el APK público anterior para comprobar que conserva vínculo y preferencias. [Canales de prueba](https://support.google.com/googleplay/android-developer/answer/9845334?hl=es)
6. Si tu cuenta personal se creó después del 13 de noviembre de 2023, configura una **prueba cerrada** con **12 participantes inscritos durante 14 días seguidos**. Solicita acceso a producción desde el panel cuando se cumpla el requisito. Una vez habilitada **Producción**, promueve la compilación probada y envíala a revisión. [Requisitos de pruebas para cuentas personales](https://support.google.com/googleplay/android-developer/answer/14151465?hl=es)

Para futuras publicaciones, el número después de `+` en `pubspec.yaml` debe subir. Si distribuyes Android en la web y en Google Play, coordina los números de compilación de los dos canales para que los usuarios puedan instalar una versión más reciente sobre la anterior.

## App Store

1. Inscríbete en el **Apple Developer Program**, que cuesta **US$99 al año** o su equivalente local. Para crear y firmar el IPA necesitas un Mac o un servicio de compilación macOS con Xcode. Apple exige Xcode 26 o posterior con el SDK de iOS 26 o posterior para las subidas actuales. El proyecto tiene un mínimo de ejecución de iOS 15. [Inscripción de Apple](https://developer.apple.com/programs/whats-included/) · [SDK exigido](https://developer.apple.com/support/upcoming-requirements/requirement-20260428a)
2. Registra `net.pccontroller.pccontroller` en **Certificates, Identifiers & Profiles**. Crea **PC Controller** en App Store Connect con ese identificador y precio gratuito. En el Mac, abre `ios/Runner.xcworkspace`, selecciona el target **Runner** y asigna tu equipo de Apple en **Signing & Capabilities**. Conserva el grupo de Keychain propio de la app que define `ios/Runner/Runner.entitlements`. [Publicar Flutter en iOS](https://docs.flutter.dev/deployment/ios)
3. Antes de archivar, prueba en un **iPhone físico** en la misma Wi-Fi que el PC. Acepta **Red local**, busca el PC por Bonjour, compara el código y vincula. Cierra y abre la app y verifica que se conserve el vínculo. Prueba la conexión por IP, el monitor horizontal y los controles multimedia. Prueba también revocar y volver a permitir **Red local** en Ajustes. Los botones físicos de volumen y el encendido por Wake-on-LAN quedan en Android en esta entrega. En iOS el volumen está en el mando y el envío UDP por difusión para Wake-on-LAN requiere un permiso especial de Apple. [Privacidad de red local en iOS](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)
4. En el Mac, desde `apps/mobile`, genera el IPA. Sube el archivo de `build/ios/ipa/` con **Transporter** o con **Distribute App → App Store Connect** en el Organizer de Xcode. En **TestFlight**, instala la compilación y repite la vinculación antes de seleccionarla para producción. [Pasos de compilación y carga](https://docs.flutter.dev/deployment/ios)

   ```bash
   flutter pub get
   flutter build ipa --release
   ```

5. Completa la ficha, capturas de los dispositivos que admite la app, clasificación por edades, **App Privacy**, URL de soporte y URL de privacidad. Responde la declaración de exportación de cifrado teniendo en cuenta que PC Controller usa TLS para su conexión con Windows. [Privacidad en App Store Connect](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy/) · [Declaración de cifrado](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/)
6. En **App Review Information**, explica que la app funciona con el agente de Windows. Incluye la URL del instalador, los pasos para conectar y un video del iPhone físico interactuando con el PC. Selecciona la compilación probada, envíala a revisión y elige cómo liberar la app al aprobarse. [Información para revisión](https://developer.apple.com/help/app-review/before-submitting-for-review/complete-review)

## Texto para revisión en ambas tiendas

> PC Controller conecta un teléfono con un PC propio que ejecuta el agente para Windows disponible en https://pc-controller.jhondgomez.com/. Conecte ambos dispositivos a la misma red Wi‑Fi. En el teléfono, seleccione el PC y confirme en Windows que el código mostrado en las dos pantallas coincide. El mando permite probar el puntero, el teclado y el volumen. Para ver el monitor, seleccione el teléfono vinculado en Windows, autorice la vista y pulse Ver pantalla en el teléfono. La app funciona sin una cuenta de PC Controller.
