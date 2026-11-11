from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.deps import get_db, require_driver
from app.models import Listing, Stop, User

from app.services.bookings import release_expired_holds

router = APIRouter(prefix="/listings", tags=["listings"])

LAGOS = timezone(timedelta(hours=1))  # Nigeria is UTC+1 all year


class ListingIn(BaseModel):
    origin_stop_id: int
    destination_stop_id: int
    departure_time: datetime
    seats_total: int = Field(ge=1, le=6)
    price_ngn: int = Field(gt=0)


def listing_out(listing: Listing, stop_names: dict) -> dict:
    return {
        "id": listing.id,
        "driver_id": listing.driver_id,
        "origin_stop_id": listing.origin_stop_id,
        "origin_stop": stop_names.get(listing.origin_stop_id),
        "destination_stop_id": listing.destination_stop_id,
        "destination_stop": stop_names.get(listing.destination_stop_id),
        "departure_time": listing.departure_time,
        "seats_total": listing.seats_total,
        "seats_available": listing.seats_available,
        "price_ngn": listing.price_ngn,
        "status": listing.status,
    }


def all_stop_names(db: Session) -> dict:
    return {s.id: s.name for s in db.query(Stop).all()}


@router.post("")
def create_listing(
    data: ListingIn,
    db: Session = Depends(get_db),
    driver: User = Depends(require_driver),
):
    if data.origin_stop_id == data.destination_stop_id:
        raise HTTPException(status_code=400, detail="Origin and destination must differ")
    if db.get(Stop, data.origin_stop_id) is None or db.get(Stop, data.destination_stop_id) is None:
        raise HTTPException(status_code=400, detail="Unknown stop")

    departure = data.departure_time
    if departure.tzinfo is None:
        departure = departure.replace(tzinfo=LAGOS)  # no timezone given = Lagos time
    if departure <= datetime.now(timezone.utc):
        raise HTTPException(status_code=400, detail="Departure must be in the future")

    listing = Listing(
        driver_id=driver.id,
        origin_stop_id=data.origin_stop_id,
        destination_stop_id=data.destination_stop_id,
        departure_time=departure,
        seats_total=data.seats_total,
        seats_available=data.seats_total,
        price_ngn=data.price_ngn,
    )
    db.add(listing)
    db.commit()
    db.refresh(listing)
    return listing_out(listing, all_stop_names(db))


@router.get("")
def search_listings(
    origin_zone_id: int | None = None,
    destination_zone_id: int | None = None,
    db: Session = Depends(get_db),
):
    release_expired_holds(db)

    query = db.query(Listing).filter(
        Listing.status == "open",
        Listing.seats_available > 0,
        Listing.departure_time > datetime.now(timezone.utc),
    )
    if origin_zone_id:
        ids = select(Stop.id).where(Stop.zone_id == origin_zone_id)
        query = query.filter(Listing.origin_stop_id.in_(ids))
    if destination_zone_id:
        ids = select(Stop.id).where(Stop.zone_id == destination_zone_id)
        query = query.filter(Listing.destination_stop_id.in_(ids))

    names = all_stop_names(db)
    return [listing_out(l, names) for l in query.order_by(Listing.departure_time).all()]