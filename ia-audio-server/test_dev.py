import librosa
import pydub
import whisper
import pydub

# REEMPLAZA ESTA RUTA por la ruta real donde extrajiste el bin de ffmpeg
pydub.AudioSegment.converter = r"C:\ffmpeg\bin\ffmpeg.exe"
pydub.AudioSegment.ffprobe = r"C:\ffmpeg\bin\ffprobe.exe"

print("OK: Entorno de IA listo en Windows")
try:
    audio = pydub.AudioSegment.silent(duration=100)
    print("OK: FFmpeg detectado correctamente")
except Exception as e:
    print(f"Error: {e}")

print("Ok Entorno de IA listo en Windows")
try:
    # Intenta detectar FFmpeg
    audio = pydub.AudioSegment.silent(duration=100)
    print("OK FFmpeg detectado correctamente")
except:
    print("❌ FFmpeg no encontrado. Revisa el PATH de Windows")