# Isla

<img src="Resources/Isla-icon.png" width="96" alt="Icono de Isla">

Isla convierte el notch del Mac en un espacio compacto para música, calendario, actividad de IA y archivos. Está hecha con SwiftUI y AppKit para macOS.

**[Descargar Isla.zip](https://github.com/joanferreres/Isla/releases/latest/download/Isla.zip)** · **[Instalación](docs/INSTALACION.md)** · **[Solución de problemas](docs/PROBLEMAS.md)** · **[Compilar](docs/COMPILAR.md)**

## Vista rápida

<p>
<img src="docs/media/feature-notch.png" width="520" alt="Isla abierta bajo el notch">
</p>

<p>
<img src="docs/media/feature-turntable.png" width="360" alt="Tocadiscos de Isla">
<img src="docs/media/feature-settings.png" width="280" alt="Ajustes: interruptores de funciones y EQ Adaptative">
</p>

<p>
<img src="docs/media/feature-changer.png" width="220" alt="Selector de discos">
<img src="docs/media/feature-eq.png" width="220" alt="Mandos Graves/Medios/Agudos">
</p>

## Funciones

### Isla dinámica

- Se abre al hacer clic dentro del notch (no al pasar el puntero).
- Carátula y controles cuando Apple Music o Spotify están sonando. Si no suena nada, el botón **▶** de la cabecera del notch reanuda la música o abre en segundo plano el último reproductor usado y empieza a sonar.
- Reparte el espacio entre música, calendario y actividad de IA.
- Se puede fijar abierta y mostrar en una o todas las pantallas. En las que no tienen notch, Isla dibuja uno encima de la barra de menús: oculto en reposo, aparece al pasar el cursor por arriba en el centro con lo más urgente (Codex trabajando, próximo evento o un límite casi agotado).

### Monitor externo: elige por qué lado pasa el ratón

Con un monitor externo conectado no hace falta ir a **Ajustes del Sistema → Pantallas → Disposición** para decir dónde está.

- Abre el notch y pulsa el icono de **dos pantallas** de la cabecera, o haz clic derecho en el notch → **Monitor externo**. El icono solo aparece si hay un monitor externo y la tapa del MacBook está abierta.
- Elige **A la izquierda**, **Arriba**, **Abajo** o **A la derecha**. Es el borde de la pantalla del MacBook por el que el ratón pasa al monitor. La marca indica el lado actual.
- El monitor se coloca **centrado** en ese borde. Si ya hay otra pantalla en ese lado, se pone a continuación. Si la barra de menús está en el monitor, ese no se mueve y es el MacBook el que se recoloca.
- Con varios monitores, el menú muestra una sección para cada uno. Las pantallas en espejo no aparecen.
- **Recuerda el lado de cada monitor** (por fabricante, modelo y número de serie). Al volver a conectarlo, si macOS lo ha puesto en otro sitio, Isla lo devuelve al lado elegido. Si lo cambias en Ajustes del Sistema con el monitor conectado, Isla adopta el nuevo lado y no lo deshace. Solo actúa al conectar el monitor, nunca al abrir la app.
- No necesita permisos. Usa la API pública de configuración de pantallas de macOS y el cambio es el mismo que harías en Ajustes del Sistema.

### Apple Music, Spotify y tocadiscos

- Fuente automática o selección manual de Apple Music / Spotify.
- Carátula, título, artista, progreso, búsqueda de posición, volumen, aleatorio y controles de reproducción en ambas apps.
- Tocadiscos a ventana completa: vinilo animado, brazo, visualizador y ambientes <kbd>⌘0</kbd>–<kbd>⌘9</kbd>.
- **Selector de discos** en el borde izquierdo: gira con el trackpad, abanico al pasar el cursor, clic en un disco para cargarlo.
- Favorita y progreso arrastrable en la barra inferior.
- Teclado: espacio, ← →, ↑ ↓.
- Mesa DJ: volumen, Graves / Medios / Agudos y presets (los de Música, aplicados por Isla; también en Spotify).
- Estilo **Adaptative**: EQ automático que analiza el audio en tu Mac (sin IA ni API) y ajusta graves, medios y agudos en cada canción.
- Widget nativo y tocadiscos compacto en el escritorio para ambas fuentes.
- **Letra y karaoke**: el botón **Letra** del tocadiscos muestra la letra sincronizada (de [LRCLIB](https://lrclib.net), solo mientras está abierta; se envían título, artista y duración). Tocar una línea salta a ese punto, y **Sincronía − / +** la corrige por canción. **Karaoke** la pone en grande y baja la voz del cantante con el deslizador **Voz** (de sin voz a 150 %); usa el mismo permiso de captura de audio que el EQ.
- Spotify tiene los mandos, el aleatorio, Graves/Medios/Agudos y el mismo EQ Adaptative. El selector de discos, la cola y las playlists son solo de Apple Music: con Spotify no aparecen.

### EQ Adaptative y toggles de funciones

- En **Ajustes → Módulos → Funciones**: música con fuente automática / Apple Music / Spotify, **EQ Adaptative**, Calendario, bandeja de archivos, tocadiscos en el escritorio y efecto de tapa.
- En el tocadiscos, el menú de estilo incluye **Adaptative** (respeta el interruptor de EQ Adaptative) y, en Apple Music, sus presets.
- Detecta la salida (AirPods, auriculares, altavoces) y adapta la curva al cambiar de dispositivo.
- **Perfiles de sonido**: cada dispositivo recuerda su modo y sus graves, medios y agudos (**Ajustes → Módulos → Perfiles de sonido**).
- Isla procesa el sonido ella misma (captura el audio de la app y lo reproduce ecualizado), así que no toca los Ajustes de Spotify ni necesita Accesibilidad para el EQ. La primera vez macOS pide permiso de **captura de audio**.

### Calendario, IA, archivos y tapa

- Calendario del día, recordatorio previo al próximo evento.
- Límites de Codex, Cursor, Claude y Antigravity (cuota por modelo, solo lectura local) en Inicio, con aviso azul al terminar un turno de Antigravity. Una cuenta conectada se mantiene visible; si la consulta falla muestra el último dato en gris.
- Avisos de límite de IA al 80 % y al 95 %, aviso si el gasto se dispara y previsión de cuándo se agota (**Ajustes → IA → Avisos**).
- Los avisos de varias IAs salen por turnos. Los chats de ChatGPT (que no dejan registro local) avisan cuando su app manda una notificación de macOS: Isla lee solo el momento, no el texto.
- Permisos desde el notch (opcional): activa en **Ajustes → IA → Permisos** y aprueba o deniega lo que pidan Claude Code o Codex. Las preguntas de Claude Code también salen en el notch y se contestan desde ahí (interruptor aparte; para la caja de siguiente paso, Isla pulsa el botón en la app y necesita Accesibilidad). Los permisos se instalan como enganche en `~/.claude/settings.json` / `~/.codex/hooks.json` (en Codex hay que autorizarlo con `/hooks`). Solo aparece si el modo de la sesión pide permiso. No funciona en Cowork ni con Cursor o Antigravity.
- Bandeja de archivos y AirDrop desde el notch.
- Efecto opcional al cerrar la tapa (MacBook con sensor).

## Requisitos

- Mac Apple Silicon (M1 o posterior). El binario actual es `arm64`.
- macOS 15 o posterior.
- Firma personal local (**no** notarizada por Apple). Ver [instalación](docs/INSTALACION.md#primer-aviso-de-macos).

## Permisos de macOS (necesarios para que todo funcione)

Concede solo lo que uses. Ruta base: **Ajustes del Sistema → Privacidad y seguridad**.

| Permiso | Dónde activarlo | Para qué |
| --- | --- | --- |
| **Automatización → Music / Spotify** | Privacidad y seguridad → Automatización → Isla → **Music** o **Spotify** | Leer la canción y controlar reproducción, posición, volumen y aleatorio. Apple Music añade playlists y EQ. |
| **Accesibilidad** | Privacidad y seguridad → Accesibilidad → activa **Isla**. Si no aparece, pulsa **Dar permiso de Accesibilidad** en la tarjeta de la pregunta: la añade a la lista. | Añadir canciones del catálogo a playlists y contestar desde el notch la caja de siguiente paso de Claude. |
| **Calendarios** | Privacidad y seguridad → Calendarios | Eventos del día y recordatorio previo. Isla solo lee. |
| **Grabación de pantalla** | Privacidad y seguridad → Grabación de pantalla y de sistema | Solo el efecto visual al cerrar la tapa. No guarda vídeo. |
| **Llavero** | Diálogo de macOS al conectar Claude/Cursor o al guardar API keys | Leer (solo para mostrar límites de uso) la sesión de Claude Desktop («Claude Safe Storage»), el OAuth de Claude Code o Cursor Safe Storage; guardar keys de Claude y ChatGPT para el EQ con IA. |
| **Archivos / capturas** (opcional) | Al activar capturas en Ajustes | Guardar en `Escritorio/capturas` y copiar al portapapeles. |

Recolocar el monitor externo no necesita ningún permiso. Isla **no** usa el micrófono. El Bluetooth solo lee el porcentaje de batería si el altavoz lo publica; no hay un interruptor aparte en Privacidad.

## Primeros pasos (setup inicial)

Tarda unos 5 minutos. Haz los pasos 1–3 y deja el resto para cuando quieras cada función.

### 1. Instalar

1. Descarga **Isla.zip** de la [última release](https://github.com/joanferreres/Isla/releases/latest) (no «Source code»).
2. Descomprime y arrastra **Isla.app** a la carpeta **Aplicaciones**.
3. Ábrela **desde Aplicaciones**. Isla no tiene ventana: vive en el **notch** y en un icono de la **barra de menús**.

### 2. Saltar el aviso de macOS (solo la primera vez)

Isla no está notarizada por Apple, así que macOS puede bloquearla al abrirla:

1. Intenta abrirla una vez y cierra el aviso.
2. Ve a **Ajustes del Sistema → Privacidad y seguridad**, baja hasta **Seguridad** y pulsa **Abrir igualmente** junto a Isla.

Más detalle en [docs/INSTALACION.md](docs/INSTALACION.md#primer-aviso-de-macos).

### 3. Abrir la isla y activar módulos

- **Haz clic dentro del notch** para abrirla (pasar el puntero no la abre). El menú de la barra o la rueda ⚙︎ llevan a **Ajustes**.
- En **Ajustes → Módulos** activa solo lo que vayas a usar: Música, Calendario, bandeja de archivos, EQ Adaptative…

### 4. Conectar cada función (opcional, en este orden)

| Quiero… | Qué hacer |
| --- | --- |
| **Música** | Ajustes → Módulos → Música: elige Automática, Apple Music o Spotify y reproduce una canción. Acepta el aviso de **Automatización** (o actívalo en Privacidad y seguridad → Automatización → Isla → Music/Spotify). |
| **EQ / tocadiscos** | Activa **EQ Adaptative** en Ajustes y acepta el permiso de captura de audio. |
| **Calendario** | Activa Calendario y concede el permiso de **Calendarios**. Isla solo lee. |
| **Consumo de IA (Codex, Cursor, Claude)** | Ver la sección siguiente. |
| **EQ Adaptative** | No necesita API keys. Si no suena nada, revisa Privacidad y seguridad → captura de audio. |
| **Archivos / AirDrop** | Arrastra archivos desde Finder al notch. No requiere permisos. |
| **Efecto de tapa** | Actívalo y concede **Grabación de pantalla** (solo para el efecto; no guarda vídeo). |

### 5. Conectar el consumo de IA (Codex, Cursor, Claude)

Isla muestra el uso de tus límites y avisa cuando una tarea de IA termina. **No pide contraseñas ni API keys**: reutiliza la sesión de las apps que ya tienes abiertas con tu cuenta.

1. Inicia sesión en la app correspondiente (**Cursor**, **Claude** de escritorio, o `claude auth login` en Claude Code) y úsala al menos una vez.
2. En Isla: **Ajustes → IA**, activa **Conectar Cursor** / **Conectar Claude** y pulsa **Actualizar** (para Claude, «Permitir acceso a Claude»).
3. macOS pedirá acceso al **llavero** («Cursor Safe Storage», «Claude Safe Storage» o «Claude Code-credentials»). Pulsa **Permitir siempre**. Tras actualizar Isla, macOS puede olvidarlo: pulsa **reconectar** en el notch y acéptalo otra vez.
4. Activa **Mostrar … en Inicio** para verlo en el notch.

Una cuenta conectada se queda en el notch aunque falle la consulta: muestra «Sin datos» o el último valor en gris («antiguo») y el motivo en Ajustes → IA. Si el dato aparece antiguo, abre la app de la cuenta (Cursor / Claude) para renovar su sesión y pulsa **Actualizar**. Si Claude sigue fallando, ejecuta `claude auth login`. Más ayuda en [Solución de problemas](docs/PROBLEMAS.md).

## Actualizaciones

Isla consulta releases públicas de GitHub (como máximo una vez por semana). También: **Buscar actualizaciones…** en el menú o en **Ajustes → General**.

Sustitución manual: sal de Isla → descarga el ZIP → reemplaza la app en Aplicaciones → vuelve a abrir.

## Versión actual

**Isla 0.8.97**.

Artefactos de release esperados: `Isla.zip` + `SHA256SUMS.txt`. Firma: identidad personal `Isla Personal Code Signing` (Team ID vacío; **sin notarización**). Gatekeeper puede pedir «Abrir igualmente».

## Desarrollo

Consulta [COMPILAR.md](docs/COMPILAR.md) para pruebas, empaquetado y publicación. Licencias de terceros: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

Isla es un proyecto independiente de Apple, OpenAI, Anthropic, Cursor y los servicios mencionados.
