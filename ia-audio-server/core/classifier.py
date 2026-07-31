import librosa
import numpy as np

def analyze_audio(file_path):
    print(f"Analizando audio en: {file_path}")
    
    # Cargar el archivo de audio
    y, sr = librosa.load(file_path, sr=None)
    
    # Extraer el tempo (BPM)
    tempo, _ = librosa.beat.beat_track(y=y, sr=sr)
    if isinstance(tempo, (np.ndarray, list)):
        bpm_final = float(tempo[0])
    else:
        bpm_final = float(tempo)
    
    # Extraer características para análisis emocional (valencia)
    # Valencia simplificada usando RMS (energía) y centroide espectral
    rms = librosa.feature.rms(y=y)[0]
    spectral_centroid = librosa.feature.spectral_centroid(y=y, sr=sr)[0]
    avg_rms = np.mean(rms)
    avg_centroid = np.mean(spectral_centroid)
    
    # Normalizar y calcular valencia (0-1, donde 1 es más positivo/alegre)
    normalized_rms = np.clip(avg_rms / 0.3, 0, 1)  # Ajustar escala según tu música
    normalized_centroid = np.clip(avg_centroid / 4000, 0, 1)  # 4000 Hz es un punto de referencia
    valence = (normalized_rms + normalized_centroid) / 2
    
    # Mapear valencia a etiquetas emocionales
    if valence > 0.7:
        emotion = "Alegre/Positivo"
    elif valence > 0.4:
        emotion = "Neutro/Relajado"
    else:
        emotion = "Triste/Negativo"
    
    # Determinar género básico (simplificado usando BPM y valencia)
    if bpm_final > 120 and valence > 0.5:
        genre = "Pop/Rock"
    elif bpm_final > 120:
        genre = "Electrónica/Dance"
    elif valence > 0.5:
        genre = "Jazz/Soul"
    else:
        genre = "Balada/Clásica"
    
    print(f"Análisis completado: {round(bpm_final, 2)} BPM | Emoción: {emotion} | Género: {genre}")

    return {
        "bpm": round(bpm_final, 2),
        "emotion": emotion,
        "valence": float(valence),
        "genre": genre,
        "sample_rate": sr
    }