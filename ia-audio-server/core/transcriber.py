import whisper
import os
from deep_translator import GoogleTranslator

# 1. Configuración de PATH para FFmpeg (Vital para Windows)
ffmpeg_path = r"C:\ffmpeg\bin"
if ffmpeg_path not in os.environ["PATH"]:
    os.environ["PATH"] += os.pathsep + ffmpeg_path

# 2. Carga del modelo (Una sola vez al inicio para mayor velocidad)
print("Cargando modelo Whisper 'tiny'...")
model = whisper.load_model("tiny", device="cpu")

def transcribe_audio(file_path, should_translate=False):
    print(f"Procesando audio: {file_path}")
    
    # 3. Ejecutar transcripción (fp16=False es para CPU)
    # verbose=True para que veas el progreso en la terminal negra
    result = model.transcribe(file_path, fp16=False, verbose=True)
    idioma_detectado = result['language']
    
    lyrics = []
    translator = GoogleTranslator(source='auto', target='es')

    for segment in result['segments']:
        texto_original = segment['text'].strip()
        traduccion = None
        
        # 4. Lógica de traducción opcional (solo si no es español)
        if should_translate and idioma_detectado != 'es':
            try:
                traduccion = translator.translate(texto_original)
            except Exception as e:
                print(f"Error traduciendo segmento: {e}")
        
        lyrics.append({
            "start": round(segment['start'], 2),
            "end": round(segment['end'], 2),
            "text": texto_original,
            "translation": traduccion 
        })
    
    print(f"Tarea finalizada. Idioma: {idioma_detectado}")
    return {
        "language": idioma_detectado,
        "translated": should_translate,
        "lyrics": lyrics
    }