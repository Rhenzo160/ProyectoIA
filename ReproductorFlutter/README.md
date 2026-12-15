# Reproductor Inteligente

Reproductor de música y vídeo con IA para Windows y Android.

## Funciones

- Biblioteca local de música con metadatos reales (título, artista, álbum,
  género y carátula incrustada) leídos directamente del archivo en Windows.
  Se admiten MP3 (ID3v1/ID3v2), FLAC, M4A/AAC, WAV y OGG/Opus.
- Escaneo **recursivo** de carpetas: encuentra álbumes en subcarpetas.
- Reproducción en streaming: radio en línea, enlaces directos y playlists
  `.m3u/.m3u8`. Las emisoras se pueden guardar.
- Subtítulos/letra automáticos con Whisper desde el servidor IA.
- Reproductor de vídeo integrado (media_kit) para archivos locales y URLs.
- Temporizador de apagado, ecualizador (Android), favoritos, historial,
  velocidad de reproducción, orden de biblioteca y búsqueda por voz.

## Ejecutar en Windows

1. Servidor IA (opcional para escuchar; necesario para letras y análisis):

   ```powershell
   cd ia-audio-server
   .\venv\Scripts\python.exe -m uvicorn main:app --reload --host 0.0.0.0 --port 8000
   ```

2. App:

   ```powershell
   ReproductorFlutter\run_windows_admin.cmd
   ```

   El lanzador pide permisos de administrador porque Flutter necesita crear
   enlaces simbólicos para los plugins. La primera compilación descarga las
   librerías de vídeo (libmpv/ANGLE) automáticamente.

   Si ya tienes el Modo desarrollador activado puedes usar directamente:

   ```powershell
   cd ReproductorFlutter
   flutter run -d windows
   ```

   Nota: el destino de instalación de CMake ya está forzado a
   `build\windows\x64\runner\Debug` (o `Release`). Si ves `MSB3073` con
   `C:/Program Files/reproductor_2`, era un `CMakeCache.txt` antiguo; no hace
   falta ejecutar como administrador para ese paso.

## Carpetas de música

Desde el menú (☰) → **Añadir carpeta** o **Escanear dispositivo**. En Windows
se buscan automáticamente `Música`, `Descargas`, `Documentos` y sus
subcarpetas (hasta 4 niveles).

Las carátulas se toman primero del archivo y, si no tiene, de una imagen
`cover/folder/front` en su carpeta.

## Vídeos

Pestaña **Vídeos** en la barra inferior. Reproduce `.mp4`, `.mkv`, `.webm`,
`.avi`, `.mov`, etc. desde tus carpetas o desde una URL directa. Al abrir un
vídeo, la música se pausa.

## Servidor IA

- `GET /status`, `GET /health`
- `POST /api/v1/analyze` (audio → BPM, emoción, género, letra)
- `WS /ws/transcribe` (subtítulos en vivo)
- `GET /api/v1/radio`, `GET /api/v1/radio/check`
- `GET/POST/DELETE /api/v1/history`
- `GET /api/v1/stats`, `GET /api/v1/playlist/{device_id}/{emotion}`

Las subidas se eliminan automáticamente después de procesarse; cada petición
programa una limpieza diferida que respeta los archivos en uso.
