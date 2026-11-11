from datetime import datetime, timezone

from sqlalchemy.orm import Session

from app.models import Booking, Listing


def release_expired_holds(db: Session) -> None:
    now = datetime.now(timezone.utc)
    expired = (
        db.query(Booking)
        .filter(Booking.status == "pending_payment", Booking.expires_at < now)
        .all()
    )
    for booking in expired:
        listing = db.get(Listing, booking.listing_id)
        if listing:
            listing.seats_available += 1
        booking.status = "expired"
    if expired:
        db.commit()