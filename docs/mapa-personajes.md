# Mapa de personajes

Abre **Herramientas de lectura → Mapa de personajes**. Elige **Generar mapa** o **Actualizar mapa** y revisa la estimación antes de pulsar **Analizar**. Abrir un mapa existente, consultar sus fichas o reorganizarlo no hace consultas a Claude.

## Uso

- Pulsa un personaje para abrir su ficha. Las relaciones y los acontecimientos se presentan por orden de aparición en el texto. Las interpretaciones se identifican en la ficha.
- Toca un dato para leer la cita y usa **Ir al texto** para saltar al EPUB. **Volver a la lectura** recupera la posición anterior mientras el lector sigue abierto.
- Busca por nombre o alias, filtra los tipos de relación y pulsa **Ver conexiones directas** para aislar un personaje. El aspa del filtro devuelve la vista general. Las flechas indican el sentido de la descripción. La ficha conserva los cambios anteriores de una relación.
- Desplaza el fondo, usa los controles de zoom o arrastra un nodo para fijarlo. Las posiciones manuales se sincronizan entre dispositivos. Los demás nodos se distribuyen automáticamente.
- **Detener** termina el bloque en curso y conserva el progreso. **Volver a cargar** recupera el último estado de Supabase. Si falla la red y el libro está abierto con una sesión válida, se puede consultar la copia local guardada para esa cuenta y libro.

## Límites de lectura y calidad

Rucio verifica el CFI del inicio de la página al abrir el mapa. El texto se obtiene con el mismo extractor del asistente, con su límite de dos millones de unidades UTF-16. Si el lector salta páginas, las anteriores al destino se consideran disponibles. En una relectura se excluye cualquier bloque que termine después de la posición actual, aunque parte de ese bloque ya se haya leído. Así una descripción basada en varias frases posteriores no aparece antes de tiempo.

Cada bloque contiene hasta 14 000 unidades UTF-16 del texto normalizado. Se agregan nombres conocidos y pasajes de apoyo recuperados con BM25 solo del texto anterior. El modelo recibe bloques sucesivos y puede omitir información, confundir homónimos o interpretar mal una cita. Rucio rechaza pasajes y personajes inexistentes, verifica el texto literal y genera los rangos CFI en el EPUB. Una cita comprobada no garantiza que la conclusión sea correcta.

## Datos y coste

Cada bloque confirmado se guarda en una fila de rucio.character_blocks con los descubrimientos en JSONB, los intervalos, el resumen SHA-256 del texto, las citas cortas y el consumo. La clave por cuenta, libro e inicio evita guardar dos versiones del mismo bloque. Rucio conserva las coordenadas en rucio.character_positions. Ambas tablas tienen RLS y borrado en cascada con el libro. La caché local se guarda en el directorio de soporte de la aplicación.

El límite diario es de 150 solicitudes por cuenta, incluidos intentos fallidos después de reservar cuota. La función usa Haiku 5.5 sin herramientas web, con un conteo previo de hasta 12 000 tokens de entrada y un máximo de 6 144 de salida. La estimación usa esos límites por bloque. El importe del mapa suma las respuestas guardadas visibles. Una interrupción después de generar y antes de guardar puede requerir repetir el último bloque. Dos dispositivos actualizando a la vez pueden consumir dos peticiones para el mismo tramo.

## Despliegue y verificación

El esquema se instala con [character_map.sql](../tool/character_map.sql). El [test SQL](../tool/character_map_test.sql) comprueba las políticas y la cuota con datos temporales dentro de una transacción que revierte. Configura únicamente el secreto RUCIO_MAP_CLAUDE_KEY en Supabase para el mapa. La función valida el token mediante auth.getUser y comprueba la propiedad del libro mediante la función SQL reserve_character_request.

```powershell
supabase functions deploy character-map --use-api --no-verify-jwt
deno test supabase/functions/character-map/extract_test.ts
node --test test/javascript/*.test.cjs
flutter analyze
flutter test --no-pub
flutter test --no-pub -d windows integration_test/character_reference_test.dart --dart-define-from-file=.env
```

La prueba de integración utiliza un EPUB ficticio en el WebView y no llama a la IA.
