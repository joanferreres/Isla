# Solución de problemas

## «This application can’t be opened» y no aparece «Abrir igualmente»

Ese mensaje genérico no permite saber la causa. Publicar el mismo ZIP en GitHub no resuelve por sí solo el bloqueo. Antes de cambiar permisos o quitar protecciones:

1. Confirma que el Mac tiene chip Apple Silicon y macOS 15 o posterior. Puedes verlo en ** → Acerca de este Mac**.
2. Descarga otra vez **Isla.zip** desde [Releases](https://github.com/joanferreres/Isla/releases), descomprímelo con macOS y mueve la app a **Aplicaciones**. No intentes abrir el ZIP como aplicación.
3. Si sigue fallando, abre Terminal y ejecuta:

```bash
open "/Applications/Isla.app"
```

Copia el mensaje completo, incluido cualquier número de error. Si no aporta detalle, comprueba el ejecutable y su firma:

```bash
ls -l "/Applications/Isla.app/Contents/MacOS/Isla"
file "/Applications/Isla.app/Contents/MacOS/Isla"
codesign --verify --deep --strict --verbose=2 "/Applications/Isla.app"
```

El ejecutable distribuido debe existir, tener permiso de ejecución y ser `arm64`. La comprobación de firma debe terminar correctamente; no demuestra que esté notarizada por Apple. Si el archivo o la firma no coinciden, vuelve a descargar y extraer el ZIP en lugar de resignarlo a ciegas.

Envía el modelo/chip, la versión exacta de macOS y el mensaje de error al propietario del repositorio. Revisa el texto antes de publicarlo y elimina rutas personales o datos de cuenta que no sean necesarios. Como alternativa puedes [compilar desde el código](COMPILAR.md) en tu Mac; esto requiere las herramientas de desarrollo.

## Aviso de desarrollador no identificado

Sigue el apartado de [primer aviso de macOS](INSTALACION.md#primer-aviso-de-macos). El botón se muestra después de intentar abrir la app y puede estar limitado por la administración del equipo. No introduzcas comandos para desactivar la seguridad del sistema completo.

## La app está abierta pero no veo una ventana

Isla vive en la barra superior y no se presenta como una ventana normal del Dock. Usa el icono de Isla en la barra de menús para abrirla o entrar en ajustes. Comprueba la selección de pantallas y prueba con el puntero dentro del notch o justo debajo.

## No aparece la carátula o no funcionan los controles

Activa Música en ajustes, reproduce una canción y comprueba el permiso de **Automatización → Music** en **Ajustes del Sistema → Privacidad y seguridad → Automatización → Isla**. El comportamiento de otras fuentes multimedia puede variar.

## Los mandos del EQ o «añadir a playlist» no hacen nada

Necesitas **Accesibilidad** para Isla. Ve a **Privacidad y seguridad → Accesibilidad**, activa Isla (o quítala y vuelve a añadirla tras reinstalar) y reabre el tocadiscos. El preset Manual se aplica por Automatización; Graves/Medios/Agudos y el popup de presets usan Accesibilidad.

## El EQ con IA no aplica estilo

1. Activa **EQ con IA** en Ajustes → Módulos → Música, o elige estilo **Claude** en el tocadiscos.
2. Guarda una API key de Claude (sk-ant-…) o ChatGPT en esos campos (llavero), o define `ANTHROPIC_API_KEY` / `OPENAI_API_KEY` en tu shell de login. La sesión de Claude Code (`claude auth login`) ya no sirve para el EQ.
3. Comprueba también Automatización → Music y Accesibilidad (el EQ final sigue pasando por Música).

## No veo eventos

Activa Calendario, revisa el permiso y los calendarios seleccionados. Si lo has denegado, cámbialo manualmente en **Privacidad y seguridad → Calendarios**. La app no debe pedirlo de forma repetida.

## Los mandos de graves/medios/agudos vuelven solos

Si el estilo era un preset de Música o Claude y al tocar un mando volvían a otra posición, era un refresco que leía el preset **Manual** antiguo en lugar de la curva activa. Desde 0.8.77 Isla lee el preset (o los deslizadores) que Música está usando, escribe las tres bandas juntas al ajustar a mano y no deja que Claude pise un ajuste en curso.

## No aparecen límites de una IA

Debes iniciar sesión con tu propia cuenta en la aplicación correspondiente y activar la conexión. macOS puede pedir acceso al **llavero** (Claude Safe Storage / Claude Code-credentials / Cursor Safe Storage): acéptalo o Isla no podrá leer la sesión. Una sesión caducada o un cambio del servicio puede impedir la lectura. Codex, Cursor y Claude **solo se muestran en el notch** cuando la consulta de límites funciona; hasta entonces configúralos en **Ajustes → IA**. No envíes tokens, archivos de autenticación ni contraseñas para pedir ayuda.

## El efecto de tapa no aparece

Requiere un sensor compatible y el permiso de Grabación de pantalla. Algunos modelos no se han probado. El efecto se atenúa de arriba abajo, acompaña la apertura inversa y se retira al mantener la tapa quieta unos tres segundos; si no ocurre, informa del modelo y macOS. La captura se usa durante el efecto y no guarda vídeo.

## Elijo un lado del monitor externo y no se mueve

- El icono de dos pantallas solo sale con un monitor externo conectado y la tapa del MacBook abierta. Con la tapa cerrada no hay pantalla del MacBook con la que colocarlo.
- Las pantallas en espejo no se pueden colocar: desactiva la duplicación en **Ajustes del Sistema → Pantallas**.
- Si la marca no cambia de lado, macOS ha rechazado el cambio. El motivo queda en el registro:

  ```bash
  log show --last 10m --info --predicate 'subsystem == "Isla" AND category == "DisplayArrangement"'
  ```

  «place requested» significa que el menú llegó a Isla. «placed» significa que macOS aplicó el cambio. «complete failed: N» lleva el código de error de macOS.

## Validación pendiente

La versión 0.8.71 incluye las pruebas automatizadas del paquete y su ZIP se valida después de extraerlo en el Mac de desarrollo. Sigue pendiente confirmar el recorrido de los clics físicos y los sensores en más equipos. No se presenta la distribución por GitHub como una solución comprobada para todos los Macs compatibles. La distribución actual usa firma personal **sin notarización**.

## No aparece el aviso de actualización

- La versión instalada debe ser 0.8.8 o posterior. Las anteriores no tienen comprobador: instala la nueva una vez desde Releases.
- Comprueba **Ajustes → General → Actualizaciones → Avisarme de nuevas versiones** y prueba **Buscar actualizaciones**.
- El aviso automático no se repite si ya pulsaste **Más tarde** para esa versión; puedes descargarla desde Ajustes o el menú.
- El modo luna sin avisos suprime el diálogo automático. La disponibilidad sigue mostrándose en Ajustes y el menú.
- Una nueva versión debe publicarse como release estable con una etiqueta superior y un archivo **Isla.zip**. Un commit nuevo, una prerelease o un borrador no bastan.
- Sin conexión o con límites de GitHub, la consulta automática no interrumpe el trabajo; reintenta manualmente cuando vuelvas a tener acceso.
