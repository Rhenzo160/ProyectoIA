from fastapi import FastAPI, UploadFile, File, WebSocket, WebSocketDisconnect, HTTPException
import shutil
import os
import json
import hashlib
import uuid

from core.classifier import analyze_audio
from core.transcriber import transcribe_audio
from utils.animator import get_animation_metadata

AUDIO_EXTENSIONS = {'.mp3', '.wav', '.m4a', '.flac', '.ogg', '.aac', '.wma'}

def _validate_audio_file(filename: str):
    ext = os.path.splitext(filename)[1].lower()
    if ext not in AUDIO_EXTENSIONS:
        raise HTTPException(
            status_code=400,
            detail=f"Formato no soportado: {ext}. Solo se aceptan archivos de audio ({', '.join(AUDIO_EXTENSIONS)})"
        )

app = FastAPI(title="Servidor de IA UNEFA - Yaracuy")

UPLOAD_DIR = "app/uploads"
CACHE_DIR = "app/cache"
os.makedirs(UPLOAD_DIR, exist_ok=True)
os.makedirs(CACHE_DIR, exist_ok=True)

def _get_cache_key(file_path: str) -> str:
    return hashlib.md5(file_path.encode()).hexdigest()

def _load_from_cache(file_path: str) -> dict | None:
    cache_key = _get_cache_key(file_path)
    cache_file = os.path.join(CACHE_DIR, f"{cache_key}.json")
    if os.path.exists(cache_file):
        with open(cache_file, "r", encoding="utf-8") as f:
            return json.load(f)
    return None

def _save_to_cache(file_path: str, data: dict):
    cache_key = _get_cache_key(file_path)
    cache_file = os.path.join(CACHE_DIR, f"{cache_key}.json")
    with open(cache_file, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)

# ──────────────────────────────────────────────
# Endpoints que Flutter espera
# ──────────────────────────────────────────────

@app.get("/")
async def root():
    return {"message": "Servidor de IA Activo y listo para Flutter"}

@app.get("/status")
async def status():
    return {"status": "ok"}

@app.post("/api/v1/user")
async def register_user(device_id: str):
    return {"status": "success", "device_id": device_id}

@app.post("/api/v1/history")
async def add_history(
    device_id: str,
    song_path: str,
    bpm: float = 120.0,
    emotion: str = "neutral",
    genre: str = "unknown",
    valence: float = 0.5,
):
    return {"status": "success"}

@app.post("/api/v1/search-voice")
async def search_voice(file: UploadFile = File(...)):
    _validate_audio_file(file.filename)
    return {"status": "success", "query": file.filename}

@app.get("/api/v1/playlist/{device_id}/{emotion}")
async def get_playlist(device_id: str, emotion: str):
    return {"status": "success", "playlist": []}

@app.post("/api/v1/analyze")
async def analyze_audio_endpoint(file: UploadFile = File(...)):
    _validate_audio_file(file.filename)
    file_path = os.path.join(UPLOAD_DIR, file.filename)
    with open(file_path, "wb") as buffer:
        shutil.copyfileobj(file.file, buffer)

    cached = _load_from_cache(file_path)
    if cached:
        return cached

    try:
        analysis = analyze_audio(file_path)
        bpm = analysis.get("bpm", 120.0)

        transcription = transcribe_audio(file_path, should_translate=True)

        lyrics = []
        for line in transcription["lyrics"]:
            lyrics.append({
                "start": line["start"],
                "end": line["end"],
                "text": line["text"],
                "translation": line.get("translation"),
            })

        emotion = transcription.get("emotion", "neutral")
        valence = 0.5
        genre = transcription.get("genre", "unknown")
        song_id = str(uuid.uuid4())

        result = {
            "status": "success",
            "data": {
                "bpm": bpm,
                "emotion": emotion,
                "valence": valence,
                "genre": genre,
                "songId": song_id,
            },
            "lyrics": lyrics,
            "sync": None,
        }

        _save_to_cache(file_path, result)
        return result

    except Exception as e:
        return {"status": "error", "message": str(e)}

# ──────────────────────────────────────────────
# Endpoint legacy (full procesamiento)
# ──────────────────────────────────────────────

@app.post("/process-full-audio/")
async def process_full_audio(file: UploadFile = File(...), translate: bool = False):
    _validate_audio_file(file.filename)
    file_path = os.path.join(UPLOAD_DIR, file.filename)

    with open(file_path, "wb") as buffer:
        shutil.copyfileobj(file.file, buffer)

    cached = _load_from_cache(file_path)
    if cached:
        return cached

    try:
        analysis = analyze_audio(file_path)
        bpm = analysis.get("bpm", 120.0)

        transcription = transcribe_audio(file_path, should_translate=translate)

        lyrics_with_animation = []
        for line in transcription["lyrics"]:
            anim_data = get_animation_metadata(line["text"], bpm, transcription["language"])
            lyrics_with_animation.append({
                "start": line["start"],
                "end": line["end"],
                "text": line["text"],
                "translation": line.get("translation"),
                "animation": anim_data,
            })

        result = {
            "status": "success",
            "metadata": {
                "bpm": bpm,
                "language": transcription["language"],
                "total_lines": len(lyrics_with_animation),
            },
            "data": lyrics_with_animation,
        }

        _save_to_cache(file_path, result)
        return result

    except Exception as e:
        return {"status": "error", "message": str(e)}

# ──────────────────────────────────────────────
# WebSocket para subtítulos en tiempo real
# ──────────────────────────────────────────────

@app.websocket("/ws/transcribe")
async def websocket_transcribe(websocket: WebSocket):
    await websocket.accept()
    try:
        mensaje = await websocket.receive_text()
        datos = json.loads(mensaje)
        filename = datos.get("filename", "")
        translate = datos.get("translate", False)

        ext = os.path.splitext(filename)[1].lower()
        if ext not in AUDIO_EXTENSIONS:
            await websocket.send_json({
                "type": "error",
                "message": f"Formato no soportado: {filename}. Solo audio ({', '.join(AUDIO_EXTENSIONS)})"
            })
            return

        file_path = os.path.join(UPLOAD_DIR, filename)
        if not os.path.exists(file_path):
            await websocket.send_json({
                "type": "error",
                "message": f"Archivo no encontrado: {filename}"
            })
            return

        cached = _load_from_cache(file_path)
        if cached:
            data_list = cached.get("data") or cached.get("lyrics") or []
            for linea in data_list:
                await websocket.send_json({
                    "type": "segment",
                    "start": linea["start"],
                    "end": linea["end"],
                    "text": linea["text"],
                    "translation": linea.get("translation"),
                    "animation": linea.get("animation"),
                })
            await websocket.send_json({
                "type": "complete",
                "metadata": cached.get("metadata", {})
            })
            return

        await websocket.send_json({
            "type": "status",
            "message": "Procesando audio con Whisper..."
        })

        analysis = analyze_audio(file_path)
        bpm = analysis.get("bpm", 120.0)

        transcription = transcribe_audio(file_path, should_translate=translate)

        lyrics_with_animation = []
        for line in transcription["lyrics"]:
            anim_data = get_animation_metadata(line["text"], bpm, transcription["language"])
            entry = {
                "start": line["start"],
                "end": line["end"],
                "text": line["text"],
                "translation": line.get("translation"),
                "animation": anim_data,
            }
            lyrics_with_animation.append(entry)

            await websocket.send_json({
                "type": "segment",
                "start": entry["start"],
                "end": entry["end"],
                "text": entry["text"],
                "translation": entry.get("translation"),
                "animation": entry.get("animation"),
            })

        result = {
            "status": "success",
            "metadata": {
                "bpm": bpm,
                "language": transcription["language"],
                "total_lines": len(lyrics_with_animation),
            },
            "data": lyrics_with_animation,
        }
        _save_to_cache(file_path, result)

        await websocket.send_json({
            "type": "complete",
            "metadata": result["metadata"],
        })

    except WebSocketDisconnect:
        print("Cliente WebSocket desconectado")
    except Exception as e:
        try:
            await websocket.send_json({"type": "error", "message": str(e)})
        except RuntimeError:
            pass
