# Actualizaciones de Windows x64

La primera instalación con el actualizador se hace de forma manual. Al entrar en la biblioteca con sesión iniciada, Rucio busca versiones nuevas si han pasado doce horas desde la última comprobación correcta. También puedes usar **Opciones → Buscar actualizaciones**. Elige **Descargar actualización** y después **Instalar y reiniciar**.

Rucio comprueba la firma Ed25519 del manifiesto, el número de compilación, el tamaño y el SHA-256 del ZIP. Descomprime la aplicación en una carpeta nueva de `%LOCALAPPDATA%\Programs\Rucio`. Solo cambia el acceso directo del escritorio y cierra la instancia anterior cuando la nueva ha mostrado el primer fotograma y ha confirmado su versión. Si no había un acceso directo para esa instalación, crea uno. La carpeta anterior se conserva para poder volver a abrirla. Los datos de usuario se mantienen separados de esas carpetas.

## Publicación

1. En el equipo de publicación, instala Python con `python -m pip install "cryptography>=40"` y configura Flutter, Supabase CLI y `.env` como en Android.
2. Comprueba los usuarios autorizados en `~/.rucio/updates.json` y la clave privada de 32 bytes en `~/.rucio/signing/windows-ed25519.key`. Conserva una copia segura fuera del equipo. La aplicación solo incluye la clave pública de `lib/config/windows_update_key.dart`.
3. Incrementa la versión y el número tras `+` en `pubspec.yaml`. Añade las notas en `docs/releases/<versión>.md`.
4. Ejecuta `flutter analyze` y `flutter test`.
5. Prepara la compilación firmada con `python tool/publish_windows_release.py --notes-file docs/releases/<versión>.md`. Quedará en `build/releases/<número>/windows`. Comprueba la aplicación antes de distribuirla.
6. Ejecuta el mismo comando añadiendo `--skip-build --publish` para publicar esa compilación. Se habilita el tipo ZIP en el bucket privado compartido con Android, se sube y verifica el archivo por usuario y por último se actualiza `<usuario>/windows/latest.json`. El número debe superar al publicado para Windows. El límite es de 50 MiB por ZIP y 200 MiB al descomprimir.

El ZIP contiene la configuración de servicios de Rucio. Mantenlo en el almacenamiento privado. Subir cambios a Git no publica una actualización.
