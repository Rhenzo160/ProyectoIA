from fastapi import FastAPI, UploadFile, File, WebSocket, WebSocketDisconnect, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from sqlalchemy import text
import asyncio
import hashlib
import json
import os
import time
import urllib.error
import urllib.request
import uuid
from contextlib import asynccontextmanager
from datetime import datetime, timedelta

from core.classifier import analyze_audio
from core.transcriber import transcribe_audio
from utils.animator import get_animation_metadata
from database import SessionLocal, User, HistoryEntry, get_song_stats

# ------------------------------------------------------
# Configuración general
# ------------------------------------------------------
APP_VERSION = "1.1.0"
START_TIME = time.time()

AUDIO_EXTENSIONS = {".mp3", ".wav", ".m4a", ".flac", ".ogg", ".aac", ".wma"}
# La voz puede venir en formatos que Whisper/FFmpeg entienden aunque no sean
# música: webm del navegador, caf de iOS, 3gp/amr de Android antiguo.
VOICE_EXTENSIONS = AUDIO_EXTENSIONS | {".webm", ".mp4", ".3gp", ".amr", ".caf"}

MAX_UPLOAD_BYTES = 120 * 1024 * 1024  # 120 MB por archivo
CACHE_TTL_DAYS = 7                    # conservar análisis en caché

# Limpieza de subidas: cada petición al servidor programa un borrado diferido.
UPLOAD_CLEANUP_DELAY_SECONDS = 20     # margen tras la última petición
UPLOAD_DELETE_GRACE_SECONDS = 90      # margen tras terminar de procesar
UPLOAD_ORPHAN_TTL_MINUTES = 10        # respaldo para archivos sin procesar

UPLOAD_DIR = "app/uploads"
CACHE_DIR = "app/cache"
os.makedirs(UPLOAD_DIR, exist_ok=True)
os.makedirs(CACHE_DIR, exist_ok=True)

# Estado de subidas en uso. Si un archivo se está analizando no se borra.
_active_uploads: dict[str, int] = {}
_upload_ready_at: dict[str, float] = {}
# Un candado por archivo evita que HTTP y WebSocket procesen lo mismo dos veces.
_analysis_locks: dict[str, asyncio.Lock] = {}
_cleanup_task: asyncio.Task | None = None

# Emisoras públicas de ejemplo para la función de streaming/radio.
# Son enlaces directos (mp3/aac) que el reproductor puede abrir tal cual.
RADIO_STATIONS = [
    {"name": "Radio Paradise (Main Mix)", "url": "https://stream.radioparadise.com/mp3-192", "genre": "Eclectic"},
    {"name": "Radio Paradise (Rock Mix)", "url": "https://stream.radioparadise.com/rock-128", "genre": "Rock"},
    {"name": "SomaFM Groove Salad", "url": "https://ice1.somafm.com/groovesalad-128-mp3", "genre": "Chillout"},
    {"name": "SomaFM Lush", "url": "https://ice1.somafm.com/lush-128-mp3", "genre": "Vocal Chill"},
    {"name": "SomaFM Beat Blender", "url": "https://ice1.somafm.com/beatblender-128-mp3", "genre": "Deep House"},
    {"name": "SomaFM Drone Zone", "url": "https://ice1.somafm.com/dronezone-128-mp3", "genre": "Ambient"},
    {"name": "SomaFM Secret Agent", "url": "https://ice1.somafm.com/secretagent-128-mp3", "genre": "Lounge"},
]

EMOTION_ALIASES = {
    "alegre": "Alegre/Positivo",
    "positivo": "Alegre/Positivo",
    "alegre/positivo": "Alegre/Positivo",
    "happy": "Alegre/Positivo",
    "neutro": "Neutro/Relajado",
    "relajado": "Neutro/Relajado",
    "neutral": "Neutro/Relajado",
    "neutro/relajado": "Neutro/Relajado",
    "triste": "Triste/Negativo",
    "negativo": "Triste/Negativo",
    "sad": "Triste/Negativo",
    "triste/negativo": "Triste/Negativo",
}


# ------------------------------------------------------
# Utilidades
# ------------------------------------------------------
def _safe_filename(filename: str) -> str:
    name = os.path.basename((filename or "").replace("\x00", "")).strip()
    if not name:
        raise HTTPException(status_code=400, detail="Nombre de archivo inválido")
    return name


def _validate_extension(filename: str, allowed: set[str]) -> str:
    ext = os.path.splitext(filename)[1].lower()
    if ext not in allowed:
        raise HTTPException(
            status_code=400,
            detail=(
                f"Formato no soportado: {ext or '(sin extensión)'}. "
                f"Solo se aceptan: {', '.join(sorted(allowed))}"
            ),
        )
    return ext


def _safe_remove(path: str) -> None:
    try:
        os.remove(path)
    except OSError:
        pass


def _copy_with_limit(src, dest: str) -> None:
    """Copia un stream de subida a disco limitando el tamaño máximo."""
    total = 0
    overflow = False
    with open(dest, "wb") as buffer:
        while True:
            chunk = src.read(1024 * 1024)
            if not chunk:
                break
            total += len(chunk)
            if total > MAX_UPLOAD_BYTES:
                overflow = True
                break
            buffer.write(chunk)
    if overflow:
        # Cerrar el archivo antes de borrarlo (Windows no permite borrar abiertos).
        _safe_remove(dest)
        raise HTTPException(
            status_code=413,
            detail=f"Archivo demasiado grande (máximo {MAX_UPLOAD_BYTES // (1024 * 1024)} MB)",
        )


def _save_upload(file: UploadFile, allowed: set[str] | None = None) -> str:
    """Guarda una subida con nombre único y devuelve la ruta."""
    filename = _safe_filename(file.filename)
    ext = _validate_extension(filename, allowed or AUDIO_EXTENSIONS)
    dest = os.path.join(UPLOAD_DIR, f"{uuid.uuid4().hex}{ext}")
    _copy_with_limit(file.file, dest)
    return dest


def _cache_key(file_path: str) -> str:
    hasher = hashlib.md5()
    with open(file_path, "rb") as f:
        for chunk in iter(lambda: f.read(8192), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def _cache_path(file_path: str) -> str:
    return os.path.join(CACHE_DIR, f"{_cache_key(file_path)}.json")


def _load_from_cache(file_path: str) -> dict | None:
    cache_file = _cache_path(file_path)
    if os.path.exists(cache_file):
        try:
            with open(cache_file, "r", encoding="utf-8") as f:
                return json.load(f)
        except (OSError, json.JSONDecodeError):
            _safe_remove(cache_file)
    return None


def _save_to_cache(file_path: str, data: dict) -> None:
    try:
        with open(_cache_path(file_path), "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
    except OSError as e:
        print(f"No se pudo guardar en caché: {e}")


def _dir_stats(path: str) -> dict:
    files = 0
    size = 0
    try:
        for name in os.listdir(path):
            full = os.path.join(path, name)
            if os.path.isfile(full):
                files += 1
                size += os.path.getsize(full)
    except OSError:
        pass
    return {"files": files, "bytes": size, "mb": round(size / (1024 * 1024), 2)}


def _cleanup_dir(path: str, max_age: timedelta) -> int:
    removed = 0
    limit = time.time() - max_age.total_seconds()
    try:
        for name in os.listdir(path):
            full = os.path.join(path, name)
            try:
                if os.path.isfile(full) and os.path.getmtime(full) < limit:
                    os.remove(full)
                    removed += 1
            except OSError:
                pass
    except OSError:
        pass
    return removed


def _upload_key(path: str) -> str:
    return os.path.abspath(path)


def _begin_upload_use(path: str) -> None:
    """Marca una subida como en uso para que la limpieza no la borre."""
    key = _upload_key(path)
    _active_uploads[key] = _active_uploads.get(key, 0) + 1
    _upload_ready_at.pop(key, None)


def _end_upload_use(path: str) -> None:
    """Libera una subida; queda lista para borrarse tras el margen."""
    key = _upload_key(path)
    count = _active_uploads.get(key, 0) - 1
    if count > 0:
        _active_uploads[key] = count
    else:
        _active_uploads.pop(key, None)
        if os.path.isfile(key):
            _upload_ready_at[key] = time.time()


def _cleanup_uploads() -> int:
    """Borra subidas terminadas; nunca toca las que están en uso."""
    removed = 0
    now = time.time()
    try:
        names = os.listdir(UPLOAD_DIR)
    except OSError:
        return 0
    for name in names:
        full = _upload_key(os.path.join(UPLOAD_DIR, name))
        if full in _active_uploads:
            continue
        try:
            if not os.path.isfile(full):
                continue
            ready = _upload_ready_at.get(full)
            if ready is not None:
                if now - ready < UPLOAD_DELETE_GRACE_SECONDS:
                    continue
            elif now - os.path.getmtime(full) < UPLOAD_ORPHAN_TTL_MINUTES * 60:
                continue
            os.remove(full)
            _upload_ready_at.pop(full, None)
            removed += 1
        except OSError:
            pass
    # Limpiar marcas de archivos que ya no existen.
    for key in list(_upload_ready_at):
        if not os.path.exists(key):
            _upload_ready_at.pop(key, None)
    return removed


async def _run_upload_cleanup() -> None:
    global _cleanup_task
    try:
        await asyncio.sleep(UPLOAD_CLEANUP_DELAY_SECONDS)
        removed = _cleanup_uploads()
        if removed:
            print(f"Limpieza: {removed} subida(s) eliminada(s) de {UPLOAD_DIR}")
    except asyncio.CancelledError:
        return
    except Exception as e:
        print(f"Error limpiando subidas: {e}")
    finally:
        _cleanup_task = None


def _schedule_upload_cleanup() -> None:
    """Programa el borrado de subidas al atender una petición."""
    global _cleanup_task
    if _cleanup_task is not None and not _cleanup_task.done():
        return
    try:
        loop = asyncio.get_running_loop()
    except RuntimeError:
        return
    _cleanup_task = loop.create_task(_run_upload_cleanup())


async def _cleanup_loop() -> None:
    while True:
        try:
            removed_uploads = _cleanup_uploads()
            removed_cache = _cleanup_dir(CACHE_DIR, timedelta(days=CACHE_TTL_DAYS))
            for key in list(_analysis_locks):
                if key not in _active_uploads and not os.path.exists(key):
                    _analysis_locks.pop(key, None)
            if removed_uploads or removed_cache:
                print(
                    f"Limpieza: {removed_uploads} subidas y "
                    f"{removed_cache} cachés eliminadas"
                )
        except asyncio.CancelledError:
            return
        except Exception as e:  # nunca debe tumbar el servidor
            print(f"Error en limpieza: {e}")
        await asyncio.sleep(3600)


@asynccontextmanager
async def lifespan(app: FastAPI):
    task = asyncio.create_task(_cleanup_loop())
    try:
        yield
    finally:
        task.cancel()
        await asyncio.gather(task, return_exceptions=True)
        if _cleanup_task is not None:
            _cleanup_task.cancel()
            await asyncio.gather(_cleanup_task, return_exceptions=True)


def _normalize_emotion(value: str) -> str:
    v = (value or "").strip().lower()
    return EMOTION_ALIASES.get(v, value)


def _ensure_user(db, device_id: str) -> User:
    user = db.query(User).filter(User.device_id == device_id).first()
    if not user:
        user = User(device_id=device_id, created_at=datetime.utcnow())
        db.add(user)
        db.commit()
        db.refresh(user)
    return user


def _check_stream_url(url: str, timeout: float = 5.0) -> dict:
    """Comprueba si una URL de audio responde (útil antes de reproducir)."""
    req = urllib.request.Request(
        url,
        method="GET",
        headers={"User-Agent": "ReproductorInteligente/1.1", "Range": "bytes=0-1023"},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            content_type = resp.headers.get("Content-Type", "")
            return {
                "ok": True,
                "status": resp.status,
                "content_type": content_type,
                "playable": (
                    "audio" in content_type
                    or "mpeg" in content_type
                    or "ogg" in content_type
                    or "octet-stream" in content_type
                ),
            }
    except urllib.error.HTTPError as e:
        return {"ok": False, "status": e.code, "content_type": "", "playable": False}
    except Exception as e:
        return {"ok": False, "status": 0, "content_type": "", "playable": False, "error": str(e)}


# ------------------------------------------------------
# Aplicación
# ------------------------------------------------------
app = FastAPI(title="Servidor de IA UNEFA - Yaracuy", version=APP_VERSION, lifespan=lifespan)

# Permitir conexión desde la app (Windows/Android/red local)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.middleware("http")
async def _programar_limpieza_de_subidas(request, call_next):
    """Cada petición programa el borrado diferido de las subidas terminadas."""
    _schedule_upload_cleanup()
    response = await call_next(request)
    _schedule_upload_cleanup()
    return response


@app.exception_handler(Exception)
async def _unhandled_exception(request, exc):  # pragma: no cover - red de seguridad
    return JSONResponse(
        status_code=500,
        content={"status": "error", "message": f"Error interno: {exc}"},
    )


# ------------------------------------------------------
# Endpoints que Flutter espera
# ------------------------------------------------------
@app.get("/")
async def root():
    return {
        "message": "Servidor de IA Activo y listo para Flutter",
        "version": APP_VERSION,
        "docs": "/docs",
    }


@app.get("/status")
async def status():
    return {
        "status": "ok",
        "service": "ia-audio-server",
        "version": APP_VERSION,
        "time": datetime.utcnow().isoformat(),
        "uptime_seconds": round(time.time() - START_TIME, 1),
        "supported_formats": sorted(AUDIO_EXTENSIONS),
        "uploads": _dir_stats(UPLOAD_DIR),
        "cache": _dir_stats(CACHE_DIR),
        "radios": len(RADIO_STATIONS),
    }


@app.get("/health")
async def health():
    db_ok = False
    db = SessionLocal()
    try:
        db.execute(text("SELECT 1"))
        db_ok = True
    except Exception as e:
        print(f"Health: base de datos no responde: {e}")
    finally:
        db.close()
    return {
        "status": "ok" if db_ok else "degraded",
        "database": db_ok,
        "uptime_seconds": round(time.time() - START_TIME, 1),
    }


@app.post("/api/v1/user")
async def register_user(device_id: str):
    db = SessionLocal()
    try:
        _ensure_user(db, device_id)
        return {"status": "success", "device_id": device_id}
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=str(e))
    finally:
        db.close()


@app.post("/api/v1/history")
async def add_history(
    device_id: str,
    song_path: str,
    bpm: float = 120.0,
    emotion: str = "neutral",
    genre: str = "unknown",
    valence: float = 0.5,
):
    db = SessionLocal()
    try:
        _ensure_user(db, device_id)
        entry = HistoryEntry(
            id=str(uuid.uuid4()),
            device_id=device_id,
            song_path=song_path,
            bpm=bpm,
            emotion=emotion,
            genre=genre,
            valence=valence,
            played_at=datetime.utcnow(),
        )
        db.add(entry)
        db.commit()
        return {"status": "success", "id": entry.id}
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=str(e))
    finally:
        db.close()


@app.get("/api/v1/history/{device_id}")
async def list_history(device_id: str, limit: int = 50):
    limit = max(1, min(limit, 500))
    db = SessionLocal()
    try:
        rows = (
            db.query(HistoryEntry)
            .filter(HistoryEntry.device_id == device_id)
            .order_by(HistoryEntry.played_at.desc())
            .limit(limit)
            .all()
        )
        return {
            "status": "success",
            "device_id": device_id,
            "history": [
                {
                    "id": r.id,
                    "song_path": r.song_path,
                    "bpm": r.bpm,
                    "emotion": r.emotion,
                    "genre": r.genre,
                    "valence": r.valence,
                    "played_at": r.played_at.isoformat() if r.played_at else None,
                }
                for r in rows
            ],
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))
    finally:
        db.close()


@app.delete("/api/v1/history/{device_id}")
async def clear_history(device_id: str):
    db = SessionLocal()
    try:
        deleted = db.query(HistoryEntry).filter(HistoryEntry.device_id == device_id).delete()
        db.commit()
        return {"status": "success", "deleted": deleted}
    except Exception as e:
        db.rollback()
        raise HTTPException(status_code=500, detail=str(e))
    finally:
        db.close()


@app.post("/api/v1/search-voice")
async def search_voice(file: UploadFile = File(...)):
    """Recibe una grabación de voz y devuelve el texto reconocido.

    Si Whisper no puede procesarla, se devuelve una consulta vacía en lugar de
    un error para que la app pueda seguir funcionando con el texto manual.
    """
    file_path = _save_upload(file, allowed=VOICE_EXTENSIONS)
    query = ""
    language = None
    segments = []
    try:
        transcription = await asyncio.to_thread(
            transcribe_audio, file_path, should_translate=False
        )
        language = transcription.get("language")
        segments = transcription.get("lyrics", [])
        query = " ".join(s["text"].strip() for s in segments if s.get("text")).strip()
    except Exception as e:
        print(f"No se pudo transcribir la voz: {e}")
    finally:
        _safe_remove(file_path)
    return {
        "status": "success",
        "query": query,
        "language": language,
        "segments": segments,
    }


@app.get("/api/v1/stats/{device_id}")
async def get_stats(device_id: str):
    db = SessionLocal()
    try:
        rows = db.query(HistoryEntry).filter(HistoryEntry.device_id == device_id).all()
        emotions: dict[str, int] = {}
        for row in rows:
            emotions[row.emotion] = emotions.get(row.emotion, 0) + 1
        return {
            "status": "success",
            "device_id": device_id,
            "total_plays": len(rows),
            "by_emotion": emotions,
            "summary": get_song_stats(db, device_id),
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))
    finally:
        db.close()


@app.get("/api/v1/playlist/{device_id}/{emotion}")
async def get_playlist(device_id: str, emotion: str):
    target = _normalize_emotion(emotion)
    target_lower = target.strip().lower()
    db = SessionLocal()
    try:
        rows = (
            db.query(HistoryEntry)
            .filter(HistoryEntry.device_id == device_id)
            .order_by(HistoryEntry.played_at.desc())
            .limit(500)
            .all()
        )
        seen = set()
        playlist = []
        for row in rows:
            if (row.emotion or "").strip().lower() != target_lower:
                continue
            if row.song_path in seen:
                continue
            seen.add(row.song_path)
            playlist.append({
                "song_path": row.song_path,
                "bpm": row.bpm,
                "emotion": row.emotion,
                "genre": row.genre,
                "valence": row.valence,
                "played_at": row.played_at.isoformat() if row.played_at else None,
            })
        return {"status": "success", "emotion": target, "playlist": playlist}
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))
    finally:
        db.close()


@app.get("/api/v1/radio")
async def radio_stations():
    """Emisoras públicas sugeridas para la reproducción en streaming."""
    return {"status": "success", "stations": RADIO_STATIONS}


@app.get("/api/v1/radio/check")
async def radio_check(url: str):
    """Verifica si un enlace de audio/radio responde antes de reproducirlo."""
    if not (url.startswith("http://") or url.startswith("https://")):
        raise HTTPException(status_code=400, detail="La URL debe empezar por http:// o https://")
    # La comprobación es bloqueante (urllib): se ejecuta fuera del event loop.
    return await asyncio.to_thread(_check_stream_url, url)


# ------------------------------------------------------
# Análisis unificado (compartido entre HTTP y WebSocket)
# ------------------------------------------------------
def _normalize_cached_result(cached: dict) -> dict:
    """Adapta resultados de caché antiguos al formato unificado."""
    meta = cached.get("metadata") if isinstance(cached.get("metadata"), dict) else {}
    data = cached.get("data") if isinstance(cached.get("data"), dict) else {}

    segments = cached.get("segments")
    if not isinstance(segments, list):
        segments = cached.get("lyrics")
    if not isinstance(segments, list):
        segments = cached.get("data") if isinstance(cached.get("data"), list) else []

    clean_segments = []
    for segment in segments or []:
        if not isinstance(segment, dict) or "start" not in segment:
            continue
        clean_segments.append({
            "start": segment.get("start", 0),
            "end": segment.get("end", 0),
            "text": segment.get("text", ""),
            "translation": segment.get("translation"),
            "animation": segment.get("animation"),
        })

    bpm = data.get("bpm", meta.get("bpm", 120.0))
    emotion = data.get("emotion", meta.get("emotion", "neutral"))
    valence = data.get("valence", meta.get("valence", 0.5))
    genre = data.get("genre", meta.get("genre", "unknown"))
    song_id = data.get("songId") or meta.get("songId") or str(uuid.uuid4())

    return {
        "status": "success",
        "data": {
            "bpm": bpm,
            "emotion": emotion,
            "valence": valence,
            "genre": genre,
            "songId": song_id,
        },
        "metadata": {
            "bpm": bpm,
            "language": meta.get("language"),
            "total_lines": len(clean_segments),
            "emotion": emotion,
            "genre": genre,
            "valence": valence,
        },
        "segments": clean_segments,
        "lyrics": clean_segments,
        "sync": cached.get("sync"),
    }


def _build_analysis_result(analysis: dict, transcription: dict) -> dict:
    bpm = float(analysis.get("bpm", 120.0))
    language = transcription.get("language")
    segments = []
    for line in transcription.get("lyrics", []):
        text = line.get("text", "")
        segments.append({
            "start": line.get("start", 0),
            "end": line.get("end", 0),
            "text": text,
            "translation": line.get("translation"),
            "animation": get_animation_metadata(text, bpm, language),
        })

    emotion = analysis.get("emotion", transcription.get("emotion", "neutral"))
    valence = analysis.get("valence", 0.5)
    genre = analysis.get("genre", transcription.get("genre", "unknown"))
    song_id = str(uuid.uuid4())

    return {
        "status": "success",
        "data": {
            "bpm": bpm,
            "emotion": emotion,
            "valence": valence,
            "genre": genre,
            "songId": song_id,
        },
        "metadata": {
            "bpm": bpm,
            "language": language,
            "total_lines": len(segments),
            "emotion": emotion,
            "genre": genre,
            "valence": valence,
        },
        "segments": segments,
        "lyrics": segments,
        "sync": None,
    }


async def _analyze_file(file_path: str, translate: bool) -> dict:
    analysis = await asyncio.to_thread(analyze_audio, file_path)
    transcription = await asyncio.to_thread(
        transcribe_audio, file_path, translate
    )
    return _build_analysis_result(analysis, transcription)


def _analysis_lock(file_path: str) -> asyncio.Lock:
    key = _upload_key(file_path)
    lock = _analysis_locks.get(key)
    if lock is None:
        lock = asyncio.Lock()
        _analysis_locks[key] = lock
    return lock


async def _get_or_create_analysis(file_path: str, translate: bool) -> dict:
    """Analiza una sola vez por archivo, aunque lleguen HTTP y WS a la vez."""
    async with _analysis_lock(file_path):
        cached = await asyncio.to_thread(_load_from_cache, file_path)
        if cached:
            return _normalize_cached_result(cached)
        result = await _analyze_file(file_path, translate)
        await asyncio.to_thread(_save_to_cache, file_path, result)
        return result


@app.post("/api/v1/analyze")
async def analyze_audio_endpoint(file: UploadFile = File(...)):
    filename = _safe_filename(file.filename)
    _validate_extension(filename, AUDIO_EXTENSIONS)
    # Se conserva el nombre original porque el WebSocket /ws/transcribe recibe
    # ese mismo nombre para localizar el archivo ya subido.
    file_path = os.path.join(UPLOAD_DIR, filename)
    _begin_upload_use(file_path)
    try:
        _copy_with_limit(file.file, file_path)
        return await _get_or_create_analysis(file_path, translate=True)
    except HTTPException:
        raise
    except asyncio.CancelledError:
        raise
    except Exception as e:
        return {"status": "error", "message": str(e)}
    finally:
        _end_upload_use(file_path)
        _schedule_upload_cleanup()


# ------------------------------------------------------
# Endpoint legacy (full procesamiento)
# ------------------------------------------------------
@app.post("/process-full-audio/")
async def process_full_audio(file: UploadFile = File(...), translate: bool = False):
    file_path = _save_upload(file)
    _begin_upload_use(file_path)
    try:
        result = await _get_or_create_analysis(file_path, translate=translate)
        return {
            "status": "success",
            "metadata": result["metadata"],
            "data": result["segments"],
        }
    except asyncio.CancelledError:
        raise
    except Exception as e:
        return {"status": "error", "message": str(e)}
    finally:
        _end_upload_use(file_path)
        _schedule_upload_cleanup()


# ------------------------------------------------------
# WebSocket para subtítulos en tiempo real
# ------------------------------------------------------
WS_FILE_WAIT_SECONDS = 120


@app.websocket("/ws/transcribe")
async def websocket_transcribe(websocket: WebSocket):
    await websocket.accept()
    _schedule_upload_cleanup()
    file_path: str | None = None
    began_use = False
    try:
        mensaje = await websocket.receive_text()
        datos = json.loads(mensaje)
        filename = _safe_filename(datos.get("filename", ""))
        translate = bool(datos.get("translate", False))

        _validate_extension(filename, AUDIO_EXTENSIONS)

        file_path = os.path.join(UPLOAD_DIR, filename)
        # La subida HTTP puede seguir en curso: esperar a que aparezca.
        waited = 0.0
        while not os.path.exists(file_path):
            if waited >= WS_FILE_WAIT_SECONDS:
                await websocket.send_json({
                    "type": "error",
                    "message": f"Archivo no encontrado: {filename}",
                })
                return
            if int(waited) % 10 == 0:
                await websocket.send_json({
                    "type": "status",
                    "message": "Esperando a que termine la subida...",
                })
            await asyncio.sleep(0.5)
            waited += 0.5

        _begin_upload_use(file_path)
        began_use = True

        await websocket.send_json({
            "type": "status",
            "message": "Analizando audio con IA...",
        })

        # Si el HTTP ya está analizando, se espera a su resultado (sin duplicar).
        result = await _get_or_create_analysis(file_path, translate=translate)

        for segment in result.get("segments", []):
            await websocket.send_json({
                "type": "segment",
                "start": segment.get("start"),
                "end": segment.get("end"),
                "text": segment.get("text", ""),
                "translation": segment.get("translation"),
                "animation": segment.get("animation"),
            })

        await websocket.send_json({
            "type": "complete",
            "metadata": result.get("metadata", {}),
        })

    except WebSocketDisconnect:
        print("Cliente WebSocket desconectado")
    except asyncio.CancelledError:
        # Apagado del servidor: salir sin dejar trazas.
        return
    except HTTPException as e:
        try:
            await websocket.send_json({"type": "error", "message": e.detail})
        except RuntimeError:
            pass
    except Exception as e:
        try:
            await websocket.send_json({"type": "error", "message": str(e)})
        except RuntimeError:
            pass
    finally:
        if began_use and file_path is not None:
            _end_upload_use(file_path)
        _schedule_upload_cleanup()
