from app.database import SessionLocal
from app.models import Zone

ZONES = [
    ("Oshodi", "mainland"),
    ("Victoria Island", "island"),
    ("Ikoyi", "island"),
    ("Lagos Island", "island"),
    ("Lekki", "island"),
]


def seed():
    db = SessionLocal()
    for name, area in ZONES:
        if not db.query(Zone).filter_by(name=name).first():
            db.add(Zone(name=name, area=area))
    db.commit()
    db.close()


if __name__ == "__main__":
    seed()