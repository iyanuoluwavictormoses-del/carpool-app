from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.database import SessionLocal
from app.models import Stop

router = APIRouter(prefix="/stops", tags=["stops"])


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


@router.get("")
def list_stops(zone_id: int | None = None, db: Session = Depends(get_db)):
    query = db.query(Stop)
    if zone_id:
        query = query.filter(Stop.zone_id == zone_id)
    return [
        {
            "id": s.id,
            "name": s.name,
            "zone_id": s.zone_id,
            "latitude": s.latitude,
            "longitude": s.longitude,
        }
        for s in query.all()
    ]