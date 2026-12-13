# Descubrir

Abre la brújula del buscador vacío en la biblioteca. Rucio usa la sesión de Supabase para consultar la función `rucio-discover`.

## Project Gutenberg

Busca por autor o título. El filtro de español se aplica a la primera página del catálogo OPDS. Pulsa **+** para importar y **Leer** para abrir el libro.

El servidor consulta los derechos que declara la ficha de Gutenberg, descarga el EPUB3 con imágenes, valida el contenedor y guarda hasta 20 MiB por archivo en `libros`. La ruta `<user_id>/gutenberg-<id>.epub` permite detectar importaciones repetidas del mismo registro. Las copias locales con otros nombres o ediciones pueden coexistir. La función usa el token del usuario y las políticas de Supabase para guardar el registro en `rucio.books`.

## Anna’s Archive

La función intenta consultar el catálogo público de EPUB sin claves ni cookies. Cuando recibe una denegación de acceso, la app permite repetir la consulta en Gutenberg o abrir el navegador. El dominio editable solo afecta al navegador. Si has obtenido un EPUB autorizado, usa **Importar EPUB** para seleccionarlo. Esta fuente carece de importación automática.

## Verificación

Desde la raíz del proyecto ejecuta las pruebas locales.

```powershell
deno test --no-lock supabase/functions/rucio-discover/catalog_test.ts
flutter analyze
flutter test
```

La comprobación de Windows consulta ambos catálogos con la sesión actual. El resultado se escribe en `discover-smoke.log` en el directorio de trabajo del proceso.

```powershell
flutter run -d windows --profile --dart-define-from-file=.env -t tool/discover_smoke.dart
```

Para comprobar también la escritura real, añade `--dart-define=IMPORT_QUIJOTE=true`. Esta opción guarda *Don Quijote* de Gutenberg en la cuenta activa, repite la importación para comprobar el identificador, consulta la portada y espera a que WebView2 confirme la apertura. El libro permanece en la cuenta después de la prueba.
