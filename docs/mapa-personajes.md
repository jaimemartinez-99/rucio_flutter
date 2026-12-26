# Mapa de personajes

Abre **Claude → Mapa de personajes** en la barra del lector. Verás directamente el nombre sugerido, el alcance y el coste estimado. Pulsa **Generar mapa** para comenzar. Si ya hay mapas, usa **Crear nuevo mapa** para abrir el formulario. La generación es manual. Rucio conserva una versión por posición analizada y permite cambiar el nombre propuesto al crearla. El botón **Ver mapas del libro** abre la lista de versiones. Cada una conserva sus datos y sus posiciones manuales sin duplicar los bloques compartidos. Abrir un mapa existente, consultar sus fichas o reorganizarlo no hace consultas a Claude.

## Uso

- Elige **Hasta mi página** o **Libro completo · 100 %**. Si el libro está marcado como terminado o el lector ha llegado al 100 %, el primer mapa propone analizar la obra completa. La extracción llega al final de la última sección legible y conserva la página abierta.
- Selecciona un nombre en el EPUB y pulsa **Claude → Mapa de personajes** para buscar su ficha en el mapa disponible. Si hay varias coincidencias puedes elegir una.
- Pulsa un personaje para abrir su ficha. Las relaciones y los acontecimientos se presentan por orden de aparición en el texto. Las interpretaciones se identifican en la ficha.
- Toca un dato para leer la cita y usa **Ir al texto** para saltar al EPUB. **Volver a la lectura** recupera la posición anterior mientras el lector sigue abierto.
- Busca por nombre o alias, filtra los tipos de relación y pulsa **Ver conexiones directas** para aislar un personaje. El aspa del filtro devuelve la vista general. Las flechas indican el sentido de la descripción. La ficha conserva los cambios anteriores de una relación.
- Desplaza el fondo, usa los controles de zoom o arrastra un nodo para fijarlo. Las posiciones manuales se sincronizan entre dispositivos. Los demás nodos se distribuyen automáticamente.
- **Detener** termina el bloque en curso y conserva el progreso. **Volver a cargar** recupera el último estado de Supabase. Si falla la red y el libro está abierto con una sesión válida, se puede consultar la copia local guardada para esa cuenta y libro.

## Límites de lectura y calidad

Rucio verifica el CFI del inicio de la página al abrir el mapa. El texto se obtiene con el mismo extractor del asistente, con su límite de dos millones de unidades UTF-16. Si el lector salta páginas, las anteriores al destino se consideran disponibles. En una relectura se excluye cualquier bloque que termine después de la posición actual, aunque parte de ese bloque ya se haya leído. Así una descripción basada en varias frases posteriores no aparece antes de tiempo.

Cada bloque contiene hasta 12 000 unidades UTF-16 del texto normalizado. Se agregan nombres conocidos y pasajes de apoyo recuperados con BM25 solo del texto anterior. El modelo recibe bloques sucesivos y puede omitir información, confundir homónimos o interpretar mal una cita. Rucio rechaza pasajes y personajes inexistentes, verifica el texto literal y genera los rangos CFI en el EPUB. Una cita comprobada no garantiza que la conclusión sea correcta.

### Identidad y parentescos

Para nuevos bloques, Rucio da prioridad a los homónimos y envía a Claude fichas breves de personajes mencionados, con su primera aparición, últimos acontecimientos y vínculos familiares sin disputas. Solo utiliza información anterior al bloque. Estas pistas se incluyen en la misma petición y pueden aumentar los tokens de entrada. Si dos personas se llaman igual, el modelo debe distinguirlas con una cita e indicar la otra identidad. Rucio comprueba que la etiqueta de parentesco concuerde con la dirección declarada.

Al abrir cualquier mapa, Rucio agrupa las citas por pareja y compara filiación, matrimonio y hermandad en ambas direcciones. Si hay contradicciones, solo dibuja un vínculo familiar cuando tiene al menos dos citas distintas, sin contar interpretaciones, y al menos el doble de apoyo que la alternativa siguiente. Es una heurística que puede equivocarse si la historia tiene parentescos poco habituales o si el modelo repite el mismo error. **Revisar vínculos en duda** abre la lista de parejas afectadas. Sus fichas conservan las referencias descartadas para poder consultar el texto original.

Esta revisión local no modifica los bloques guardados ni solicita otra extracción. Tampoco crea relaciones ausentes a partir de otros vínculos.

## Datos y coste

Cada bloque confirmado se guarda en una fila de rucio.character_blocks con los descubrimientos en JSONB, los intervalos, el resumen SHA-256 del texto, las citas cortas y el consumo. La clave por cuenta, libro e inicio evita guardar dos versiones del mismo bloque. Rucio guarda el nombre, las coordenadas y el límite de cada versión en rucio.character_versions, con compatibilidad con los mapas anteriores de rucio.character_positions. Estas tablas tienen RLS y borrado en cascada con el libro. La caché local se guarda en el directorio de soporte de la aplicación.

El límite diario es de 150 solicitudes por cuenta, incluidos intentos fallidos después de reservar cuota. La función usa Haiku 5.5 sin herramientas web, con un presupuesto de 12 000 tokens de entrada y un máximo de 8 192 de salida. Si la petición completa, incluido el esquema, ocupa hasta 9 000 bytes en UTF-8, se omite la consulta de conteo. Por encima de ese umbral se cuenta antes de generar. La estimación es informativa y usa esos valores por bloque. Si hay exceso de entrada o una respuesta se trunca por falta de tokens, Rucio divide solo el bloque afectado y continúa. Al reabrir un análisis incompleto, **Reanudar mapa** parte del primer bloque pendiente. La cifra de la estimación solo incluye los bloques pendientes.

Rucio comprueba diferencias tipográficas de espacios, comillas y rayas y conserva siempre el texto original del EPUB. Si una cita larga está en otro pasaje del mismo bloque, se recupera solo si es inequívoca. Si todos los datos nuevos de un bloque fallan la validación, se intenta dividirlo una vez para obtener citas más precisas. Los fragmentos que siguen sin aportar citas verificables quedan registrados sin afirmaciones y el mapa avisa de ello. Los reintentos pueden aumentar el coste. El importe del mapa incluye las respuestas visibles y el coste de las respuestas truncadas que se haya podido asociar al siguiente bloque guardado. Una interrupción después de generar y antes de guardar puede requerir repetir el último bloque. Dos dispositivos actualizando a la vez pueden consumir dos peticiones para el mismo tramo.

## Rendimiento del mapa

Los bloques se envían a Claude de uno en uno. Mientras llega una respuesta se prepara localmente la siguiente ampliación del índice BM25. Se recalcula el tramo final que puede cambiar al añadir texto. Los nombres, los vínculos y la consulta de búsqueda se calculan después de validar y guardar el bloque anterior. Si cambia el límite por una división o un reintento, se descarta la preparación que ya no corresponde.

Para resolver citas, el lector reutiliza el orden de las secciones del último límite verificado. Comprueba el texto de cada sección citada y vuelve a construir los rangos CFI. Si cambia el límite vuelve a recorrer el prefijo.

En cada bloque nuevo, `usage` incluye tiempos en milisegundos. `prepare_ms` mide la preparación que sigue pendiente al empezar el bloque. `request_ms` incluye la red y la función, dentro de la cual `count_ms` y `claude_ms` miden el conteo y la generación. `counted` indica si se pidió el conteo. `validate_ms` incluye la comprobación de citas y sus rangos. La pantalla estima el tiempo restante a partir de los últimos cinco bloques completados en la sesión, incluidos sus reintentos y el guardado.

## Despliegue y verificación

El esquema se instala con [character_map.sql](../tool/character_map.sql) y después [character_versions.sql](../tool/character_versions.sql). El [test SQL](../tool/character_map_test.sql) comprueba las políticas y la cuota con datos temporales dentro de una transacción que revierte. Configura únicamente el secreto RUCIO_MAP_CLAUDE_KEY en Supabase para el mapa. La función valida el token mediante auth.getUser y comprueba la propiedad del libro mediante la función SQL reserve_character_request.

```powershell
supabase functions deploy character-map --use-api --no-verify-jwt
deno test supabase/functions/character-map/extract_test.ts
node --test test/javascript/*.test.cjs
flutter analyze
flutter test --no-pub
flutter test --no-pub -d windows integration_test/character_reference_test.dart --dart-define-from-file=.env
```

La prueba de integración utiliza un EPUB ficticio en el WebView y no llama a la IA.
