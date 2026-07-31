# app/utils/animator.py

def get_animation_metadata(text, bpm, language):
    speed = "fast" if bpm > 120 else "smooth"
    text_lower = text.lower()
    effect = "fade" 
    color = "#FFFFFF" 

    # Lógica de sentimientos y palabras clave
    if any(word in text_lower for word in ["love", "amor", "baby", "heart", "corazón"]):
        color = "#FF69B4" 
        effect = "pulse"
    elif any(word in text_lower for word in ["fire", "fuego", "burn", "hot", "calor", "shining"]):
        color = "#FFD700" # Dorado/Fuego
        effect = "shake"
    elif bpm > 140:
        effect = "bounce"
        color = "#00FF00" # Verde para ritmos altos

    return {
        "speed": speed,
        "effect": effect,
        "color": color
    }