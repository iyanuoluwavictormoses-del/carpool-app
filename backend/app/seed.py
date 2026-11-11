from app.database import SessionLocal
from app.models import Zone, Stop

ZONES = [
    ("Oshodi", "mainland"),
    ("Iyana Oworo", "mainland"),
    ("Victoria Island", "island"),
    ("Ikoyi", "island"),
    ("Lagos Island", "island"),
    ("Lekki", "island"),
]

# (zone name, stop name, latitude, longitude)
STOPS = [
    ("Oshodi", "Oshodi Bus Terminal", 6.554914043618868, 3.3519810765639892),
    ("Lekki", "Lekki Phase 1 Stop", 6.437387845782317, 3.457769351948006),
    ("Victoria Island", "Eko Hotel Stop", 6.426792499036136, 3.4306235500940896),
    ("Ikoyi", "Ikoyi Stop", 6.451721306910351, 3.4115971231119464),
    ("Lagos Island", "CMS Stop", 6.450511833723344, 3.3906235040587234),
    ("Iyana Oworo", "Iyana Oworo Stop", 6.524444, 3.379167),
]


def seed():
    db = SessionLocal()

    for name, area in ZONES:
        if not db.query(Zone).filter_by(name=name).first():
            db.add(Zone(name=name, area=area))
    db.commit()

    for zone_name, stop_name, lat, lng in STOPS:
        zone = db.query(Zone).filter_by(name=zone_name).first()
        if zone is None:
            print(f"Skipped '{stop_name}': no zone named '{zone_name}'")
            continue
        exists = db.query(Stop).filter_by(name=stop_name, zone_id=zone.id).first()
        if not exists:
            db.add(Stop(name=stop_name, zone_id=zone.id, latitude=lat, longitude=lng))
    db.commit()
    db.close()


if __name__ == "__main__":
    seed()