# Descubrir

Abre la brújula del buscador vacío en la biblioteca. Rucio usa la sesión de Supabase para consultar la función `rucio-discover`.

## Project Gutenberg

Busca por autor o título. El filtro de español se aplica a la primera página del catálogo OPDS. Pulsa **+** para importar y **Leer** para abrir el libro.

El servidor consulta los derechos que declara la ficha de Gutenberg, descarga el EPUB3 con imágenes, valida el contenedor y guarda hasta 20 MiB por archivo en `libros`. La ruta `<user_id>/gutenberg-<id>.epub` permite detectar importaciones repetidas del mismo registro. Las copias locales con otros nombres o ediciones pueden coexistir. La función usa el token del usuario y las políticas de Supabase para guardar el registro en `rucio.books`.

## Anna’s Archive

Selecciona el dominio del catálogo y pulsa **Buscar en Rucio**. La vista integrada conserva la consulta, el filtro EPUB y el idioma. Puedes navegar, volver atrás, repetir la búsqueda o cerrar la vista. Las verificaciones y los posibles rechazos de acceso dependen del sitio. El selector solo contiene los tres dominios publicados por el proyecto al implementar esta versión.

En Windows, mientras está abierta la vista integrada, Rucio detecta archivos EPUB nuevos en Descargas, incluidos los que puedan proceder de otra aplicación. Comprueba el nombre antes de confirmar. En Android la WebView ofrece importar la descarga desde una URL HTTPS directa, sin reenviar la sesión web. Si el servidor pide cookies o el archivo se guarda en otra carpeta, selecciona **Importar EPUB**.

La importación directa requiere confirmación, admite hasta 32 MiB y utiliza la huella SHA-256 del archivo para distinguir descargas del catálogo. Las copias importadas por otras vías tienen nombres independientes.

**Consultar servidor** mantiene la consulta opcional de Supabase sin claves ni cookies. La función usa sus propios dominios. También puedes abrir la búsqueda en el navegador del sistema.

## Verificación

Desde la raíz del proyecto ejecuta las pruebas locales.

```powershell
deno test --no-lock supabase/functions/rucio-discover/catalog_test.ts
flutter analyze
flutter test
flutter test test/catalog_download_test.dart
```

En Windows, `flutter run -d windows --profile --dart-define-from-file=.env -t tool/catalog_browser_smoke.dart` comprueba la navegación pública en WebView2 y registra el resultado en `catalog-browser.log`. Con `--dart-define=TEST_EPUB_DOWNLOAD=true` descarga una copia de *Don Quijote* de Gutenberg en Descargas y detecta el diálogo sin confirmar la subida.

La comprobación de Windows consulta ambos catálogos con la sesión actual. El resultado se escribe en `discover-smoke.log` en el directorio de trabajo del proceso.

```powershell
flutter run -d windows --profile --dart-define-from-file=.env -t tool/discover_smoke.dart
```

Para comprobar también la escritura real, añade `--dart-define=IMPORT_QUIJOTE=true`. Esta opción guarda *Don Quijote* de Gutenberg en la cuenta activa, repite la importación para comprobar el identificador, consulta la portada y espera a que WebView2 confirme la apertura. El libro permanece en la cuenta después de la prueba.
