# Descubrir

Abre la brújula del buscador vacío en la biblioteca. La función `rucio-discover` se usa para Gutenberg y la consulta opcional al servidor de Anna’s Archive.

## Z-Library

Elige un **Dominio del catálogo**. Rucio recuerda tu elección en este dispositivo por separado para cada catálogo. Si el sitio no responde, vuelve a Descubrir y cambia el dominio. Se mantienen el texto y los filtros. La lista se basa en la [guía de acceso de la comunidad de Z-Library](https://www.reddit.com/r/zlibrary/wiki/index/access/) de octubre de 2026 y puede cambiar.

Pulsa **Abrir Z-Library** para visitar la portada o introduce un título, autor o ISBN y pulsa **Buscar en Rucio**. La vista integrada abre la búsqueda en el dominio seleccionado con el filtro EPUB y, si lo activas, el de español. La consulta de Z-Library no pasa por la función de Supabase.

Si el catálogo requiere una verificación o iniciar sesión, completa ese paso en el sitio. Las condiciones de acceso y la disponibilidad de los archivos dependen del catálogo. Rucio no solicita una clave de Z-Library. El botón **Buscar en el navegador** abre el navegador externo, cuya sesión puede ser distinta.

## Project Gutenberg

Busca por autor o título. El filtro de español se aplica a la primera página del catálogo OPDS. Pulsa **+** para importar y **Leer** para abrir el libro.

El servidor consulta los derechos que declara la ficha de Gutenberg, descarga el EPUB3 con imágenes, valida el contenedor y guarda hasta 20 MiB por archivo en `libros`. La ruta `<user_id>/gutenberg-<id>.epub` permite detectar importaciones repetidas del mismo registro. Las copias locales con otros nombres o ediciones pueden coexistir. La función usa el token del usuario y las políticas de Supabase para guardar el registro en `rucio.books`.

## Anna’s Archive

Selecciona el dominio del catálogo y pulsa **Buscar en Rucio**. La vista integrada conserva la consulta, el filtro EPUB y el idioma. Puedes navegar, volver atrás, repetir la búsqueda o cerrar la vista. Las verificaciones y los posibles rechazos de acceso dependen del sitio. El selector solo contiene los tres dominios publicados por el proyecto al implementar esta versión.

**Consultar servidor** mantiene la consulta opcional de Supabase sin claves ni cookies. La función usa sus propios dominios. También puedes abrir la búsqueda en el navegador del sistema.

## Importar desde la vista integrada

En Windows, mientras está abierta la vista integrada, Rucio detecta archivos EPUB nuevos en Descargas, incluidos los que puedan proceder de otra aplicación. Comprueba el nombre antes de confirmar. En Android la WebView ofrece importar la descarga desde una URL HTTPS directa, sin reenviar la sesión web. Si el servidor pide cookies o el archivo se guarda en otra carpeta, selecciona **Importar EPUB**.

La importación directa requiere confirmación, admite hasta 32 MiB y utiliza la huella SHA-256 del archivo para distinguir descargas del catálogo. Las copias importadas por otras vías tienen nombres independientes.

Al confirmar la importación directa, espera a que se complete la subida para pulsar **Leer ahora**.

## Verificación

Desde la raíz del proyecto ejecuta las pruebas locales.

```powershell
deno test --no-lock supabase/functions/rucio-discover/catalog_test.ts
flutter analyze
flutter test
flutter test test/catalog_download_test.dart
```

En Windows, `flutter run -d windows --profile --dart-define-from-file=.env -t tool/catalog_browser_smoke.dart` comprueba la navegación pública en WebView2 y registra el resultado en `catalog-browser.log`. Añade `--dart-define=TEST_Z_LIBRARY=true` para comprobar los resultados de *Don Quijote* en Z-Library. Con `--dart-define=TEST_EPUB_DOWNLOAD=true` descarga una copia de *Don Quijote* de Gutenberg en Descargas y detecta el diálogo sin confirmar la subida.

Si además especificas `--dart-define=TEST_PUBLIC_EPUB=true` junto con `TEST_Z_LIBRARY`, la prueba intenta pulsar el enlace visible de descarga en una ficha de *Don Quijote* de Cervantes y comprueba si se abre el diálogo. Puede guardar un archivo en Descargas. No confirma la subida ni introduce credenciales.

La comprobación del servidor en Windows consulta Gutenberg y Anna’s Archive con la sesión actual. El resultado se escribe en `discover-smoke.log` en el directorio de trabajo del proceso.

```powershell
flutter run -d windows --profile --dart-define-from-file=.env -t tool/discover_smoke.dart
```

Para comprobar también la escritura real, añade `--dart-define=IMPORT_QUIJOTE=true`. Esta opción guarda *Don Quijote* de Gutenberg en la cuenta activa, repite la importación para comprobar el identificador, consulta la portada y espera a que WebView2 confirme la apertura. El libro permanece en la cuenta después de la prueba.
