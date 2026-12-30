# Problemas y respuestas

## Falta una imagen nueva

- Una carpeta de red se lee cada cinco minutos. Espere un poco.
- Compruebe si hay un filtro activo. El panel lo indica bajo el campo de búsqueda.
- Compruebe **Incluir subcarpetas** en el menú de las flechas.
- Si la búsqueda automática está desactivada en Ajustes > Carpetas, use **Buscar imágenes nuevas**.
- Los archivos SVG, ICO e ICNS solo aparecen en el Mac, con **Mostrar imágenes vectoriales e iconos** activado en Ajustes > Carpetas.

## Una carpeta está gris

Su disco o unidad de red no está conectado. La app conserva sus imágenes, estrellas y álbumes y los muestra de nuevo cuando vuelve.

## Una imagen tiene una fecha equivocada

Si un archivo no tiene fecha de la cámara, la app usa la del archivo. En los detalles pone entonces «Fecha del archivo».

## No se puede leer

El archivo está dañado o en un formato que la app no conoce. Los formatos están en [Archivos y papelera](files.md).

## Un vídeo no se reproduce

El Mac no puede reproducir todos los tipos de vídeo. Haga clic derecho en él, elija **Abrir en otra app** y pruebe otro reproductor.

## Dónde está la biblioteca

- Mac: `~/Library/Application Support/Bamboo Pictures`
- Linux: `~/.local/share/bamboo-pictures`
- Windows: `%APPDATA%\bamboo-pictures`

Haga copia de esta carpeta para conservar sus estrellas y álbumes. El archivo `albums.json` los contiene como texto legible. Junto a él hay copias de los últimos diez días con cambios: `albums-<fecha>.json`.

## Espacio en el disco y eliminar la app

En el Mac, Ajustes > Almacenamiento muestra cuánto ocupan las miniaturas y la biblioteca. Están solo en el disco de tu Mac. La app prepara las miniaturas por adelantado, en cuanto ha leído las carpetas, para que luego no tengas que esperarlas. Las imágenes que miras van primero, y en el modo de bajo consumo espera. **Tamaño máximo de la caché** fija cuánto pueden ocupar, de 500 MB a 20 GB. El valor inicial es 2 GB, y en 1 GB caben unas 10 000 miniaturas. **Eliminar** borra las miniaturas y la app las crea de nuevo cuando hacen falta.

**Quitar Bamboo Pictures…** en el mismo lugar borra las miniaturas y los ajustes y mueve la biblioteca y la app a la Papelera. Si solo arrastras la app a la Papelera, sus datos se quedan en el disco. Tus imágenes y los archivos `.bamboo` con las ediciones se quedan en ambos casos. macOS conserva una pequeña carpeta vacía en `~/Library/Containers`, sin nada sobre tus imágenes.
