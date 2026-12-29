# Problemas y respuestas

## Falta una imagen nueva

- Una carpeta de red se lee cada cinco minutos. Espere un poco.
- Compruebe si hay un filtro activo. El panel lo indica bajo el campo de búsqueda.
- Compruebe **Incluir subcarpetas** en el menú de las flechas.
- Si la búsqueda automática está desactivada en Ajustes > Carpetas, use **Buscar imágenes nuevas**.

## Una carpeta está gris

Su disco o unidad de red no está conectado. La app conserva sus imágenes, estrellas y álbumes y los muestra de nuevo cuando vuelve.

## Una imagen tiene una fecha equivocada

Si un archivo no tiene fecha de la cámara, la app usa la del archivo. En los detalles pone entonces «Fecha del archivo».

## No se puede leer

El archivo está dañado o en un formato que la app no conoce. Los formatos están en [Archivos y papelera](files.md).

## Dónde está la biblioteca

- Mac: `~/Library/Application Support/Bamboo Pictures`
- Linux: `~/.local/share/bamboo-pictures`
- Windows: `%APPDATA%\bamboo-pictures`

Haga copia de esta carpeta para conservar sus estrellas y álbumes. El archivo `albums.json` los contiene como texto legible. Junto a él hay copias de los últimos diez días con cambios: `albums-<fecha>.json`.
