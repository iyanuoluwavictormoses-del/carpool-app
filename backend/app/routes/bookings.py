from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.deps import get_current_user, get_db
from app.models import Booking, Listing, Stop, User
from app.services.bookings import release_expired_holds

router = APIRouter(prefix="/bookings", tags=["bookings"])

HOLD_MINUTES = 10


class BookingIn(BaseModel):
    listing_id: int


def booking_out(booking: Booking, db: Session) -> dict:
    listing = db.get(Listing, booking.listing_id)
    origin = db.get(Stop, listing.origin_stop_id) if listing else None
    destination = db.get(Stop, listing.destination_stop_id) if listing else None
    return {
        "id": booking.id,
        "listing_id": booking.listing_id,
        "status": booking.status,
        "amount_ngn": booking.amount_ngn,
        "expires_at": booking.expires_at,
        "origin_stop": origin.name if origin else None,
        "destination_stop": destination.name if destination else None,
        "departure_time": listing.departure_time if listing else None,
    }


@router.post("")
def create_booking(
    data: BookingIn,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    release_expired_holds(db)

    # Lock the ride's row so two people can't take the last seat at once
    listing = db.execute(
        select(Listing).where(Listing.id == data.listing_id).with_for_update()
    ).scalar_one_or_none()

    if listing is None:
        raise HTTPException(status_code=404, detail="Ride not found")
    if listing.driver_id == user.id:
        raise HTTPException(status_code=400, detail="You cannot book your own ride")
    if listing.status != "open" or listing.departure_time <= datetime.now(timezone.utc):
        raise HTTPException(status_code=400, detail="This ride is no longer available")
    if listing.seats_available < 1:
        raise HTTPException(status_code=409, detail="No seats left on this ride")

    already = (
        db.query(Booking)
        .filter(
            Booking.listing_id == listing.id,
            Booking.passenger_id == user.id,
            Booking.status.in_(["pending_payment", "confirmed"]),
        )
        .first()
    )
    if already:
        raise HTTPException(status_code=400, detail="You already booked this ride")

    listing.seats_available -= 1
    booking = Booking(
        listing_id=listing.id,
        passenger_id=user.id,
        amount_ngn=listing.price_ngn,
        expires_at=datetime.now(timezone.utc) + timedelta(minutes=HOLD_MINUTES),
    )
    db.add(booking)
    db.commit()
    db.refresh(booking)
    return booking_out(booking, db)


@router.get("/me")
def my_bookings(
    db: Session = Depends(get_db), user: User = Depends(get_current_user)
):
    release_expired_holds(db)
    bookings = (
        db.query(Booking)
        .filter(Booking.passenger_id == user.id)
        .order_by(Booking.id.desc())
        .all()
    )
    return [booking_out(b, db) for b in bookings]


@router.post("/{booking_id}/cancel")
def cancel_booking(
    booking_id: int,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    booking = db.get(Booking, booking_id)
    if booking is None or booking.passenger_id != user.id:
        raise HTTPException(status_code=404, detail="Booking not found")
    if booking.status not in ("pending_payment", "confirmed"):
        raise HTTPException(status_code=400, detail="This booking can't be cancelled")

    listing = db.get(Listing, booking.listing_id)
    if listing:
        listing.seats_available += 1
    booking.status = "cancelled"
    db.commit()
    db.refresh(booking)
    return booking_out(booking, db)