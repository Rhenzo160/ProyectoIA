from sqlalchemy import create_engine, Column, String, Float, DateTime, ForeignKey
from sqlalchemy.ext.declarative import declarative_base
from sqlalchemy.orm import sessionmaker
from datetime import datetime

# Crear motor de base de datos SQLite
engine = create_engine("sqlite:///./ia_audio_server.db", connect_args={"check_same_thread": False})

# Sesión local para interactuar con la BD
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

# Clase base para modelos
Base = declarative_base()

# Modelo de Usuario (Device ID)
class User(Base):
    __tablename__ = "users"
    
    device_id = Column(String, primary_key=True, index=True)
    created_at = Column(DateTime, default=datetime.utcnow)

# Modelo de Historial de reproducción/emociones
class HistoryEntry(Base):
    __tablename__ = "history"
    
    id = Column(String, primary_key=True, index=True)  # ID único (podemos usar UUID)
    device_id = Column(String, ForeignKey("users.device_id"), index=True)
    song_path = Column(String, index=True)
    bpm = Column(Float)
    emotion = Column(String, index=True)
    genre = Column(String)
    valence = Column(Float)
    played_at = Column(DateTime, default=datetime.utcnow)

# Crear tablas en la BD
Base.metadata.create_all(bind=engine)


def get_song_stats(db, device_id: str):
    rows = db.query(HistoryEntry).filter(HistoryEntry.device_id == device_id).all()
    return {
        "total": len(rows),
        "emotions": {e: sum(1 for r in rows if r.emotion == e) for e in set(r.emotion for r in rows)},
    }
